import AVFoundation
import Carbon
import CoreAudio
import AppKit

enum VirtualMicrophonePolicy {
    static let deviceUID="MiRemoteV2ch_UID"
    static func find()->AudioDeviceID? {
        var uid = deviceUID as CFString
        var id=AudioDeviceID(kAudioObjectUnknown)
        var address=AudioObjectPropertyAddress(mSelector:kAudioHardwarePropertyTranslateUIDToDevice,mScope:kAudioObjectPropertyScopeGlobal,mElement:0)
        var size=UInt32(MemoryLayout.size(ofValue:id))
        let status=withUnsafePointer(to:&uid){ ptr in
            AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject),&address,
              UInt32(MemoryLayout<CFString>.size),ptr,&size,&id)
        }
        return status==noErr && id != kAudioObjectUnknown ? id : nil
    }
}

final class Output {
    private var engine:AVAudioEngine?
    private var player:AVAudioPlayerNode?
    private var id:AudioDeviceID=0
    private let format=AVAudioFormat(standardFormatWithSampleRate:16000,channels:1)!
    private var routeOK:Bool {
        guard let unit=engine?.outputNode.audioUnit else {return false}
        var actual:AudioDeviceID=0
        var size=UInt32(MemoryLayout<AudioDeviceID>.size)
        return AudioUnitGetProperty(unit,kAudioOutputUnitProperty_CurrentDevice,kAudioUnitScope_Global,0,&actual,&size)==noErr && actual==id
    }
    func close(){
        player?.stop();engine?.stop();engine=nil;player=nil;id=0
    }
    func prepare()->Bool {
        guard var target=VirtualMicrophonePolicy.find() else {close();return false}
        if engine?.isRunning==true, id==target,routeOK {return true}
        close()
        let e=AVAudioEngine(),p=AVAudioPlayerNode()
        e.attach(p)
        e.connect(p,to:e.mainMixerNode,format:format)
        guard let unit=e.outputNode.audioUnit,
              AudioUnitSetProperty(unit,kAudioOutputUnitProperty_CurrentDevice,kAudioUnitScope_Global,0,&target,UInt32(MemoryLayout<AudioDeviceID>.size))==noErr else {return false}
        do {
            e.prepare()
            try e.start()
            engine=e;player=p;id=target
            guard routeOK else {close();return false}
            return true
        } catch {e.stop();return false}
    }
    func write(_ samples:[Int16],done:@escaping ()->Void)->Bool {
        guard let player,engine?.isRunning==true,routeOK,!samples.isEmpty,
              let buffer=AVAudioPCMBuffer(pcmFormat:format,frameCapacity:AVAudioFrameCount(samples.count)),
              let floats=buffer.floatChannelData?[0] else {return false}
        buffer.frameLength=buffer.frameCapacity
        for i in samples.indices {floats[i]=Float(samples[i])/32768}
        player.scheduleBuffer(buffer,completionCallbackType:.dataPlayedBack){ _ in DispatchQueue.main.async{done()} }
        if !player.isPlaying {player.play()}
        return true
    }
}

final class InputMethod {
    static let doubao="com.bytedance.inputmethod.doubaoime.pinyin"
    static var available:Bool {SystemInputSourceCatalog.isSelectable(doubao)}
    private var previous:String?
    private var timer:Timer?
    private(set) var pressed=false
    static func select(_ id:String)->Bool {
        let options=[kTISPropertyInputSourceID as String:id] as CFDictionary
        let sources=TISCreateInputSourceList(options,false).takeRetainedValue() as NSArray
        guard let source=sources.firstObject else {return false}
        return TISSelectInputSource((source as! TISInputSource))==noErr
    }
    func prepare()->Bool {
        timer?.invalidate()
        guard Self.available else {return false}
        let current=SystemInputSourceCatalog.currentSelectableInputSourceID()
        if current != Self.doubao {
            guard Self.select(Self.doubao) else {return false}
            previous=current
        }
        return true
    }
    func press()->Bool {
        guard !pressed,AXIsProcessTrusted(),KeySender.edge(63,true,.maskSecondaryFn) else {return false}
        pressed=true;return true
    }
    func release(immediate:Bool){
        if pressed {KeySender.edge(63,false,[]);pressed=false}
        timer?.invalidate()
        guard previous != nil else {return}
        if immediate {restore()} else {timer=later(1.5){[weak self] in self?.restore()}}
    }
    private func restore(){
        if let previous, SystemInputSourceCatalog.currentSelectableInputSourceID()==Self.doubao {
            _=Self.select(previous)
        }
        previous=nil
    }
}

// One queue per physical press. Do not let a new press truncate a previous tail.
final class Voice {
    private final class Utterance {
        var waiting=[Int16]()
        var ended=false
        var pending=0
        var received=0
        var played=0
        var gate=VoiceStartAudioGate()
        var started=uptime
        var inFlight=false
    }
    private var queue=[Utterance]()
    let output=Output()
    private let input=InputMethod()
    private var poll:Timer?,limit:Timer?,idle:Timer?
    private let probe=DispatchQueue(label:"local.xiaomimic.reader")
    private(set) var state="待命"
    private(set) var sessions=0
    private(set) var delivered=0
    private(set) var reader="尚未检测"
    var changed:()->Void = {}
    var active:Bool {!queue.isEmpty}
    func begin()->Bool {
        guard AXIsProcessTrusted(),InputMethod.available else {state="缺少辅助功能权限或豆包输入法";changed();return false}
        guard queue.count<5,queue.last?.ended != false else {return false}
        idle?.invalidate()
        queue.append(Utterance())
        if queue.count==1 {open()}
        return active
    }
    private func open(){
        guard let u=queue.first else {return}
        guard output.prepare() else {abort("虚拟麦克风无法启动");return}
        guard input.prepare() else {abort("无法切换到豆包输入法");return}
        u.started=uptime
        state="正在准备听写";changed()
        pressWhenReady(u)
    }
    private func pressWhenReady(_ u:Utterance){
        guard queue.first === u else {return}
        if SystemInputSourceCatalog.currentSelectableInputSourceID() != InputMethod.doubao {
            if uptime-u.started>0.6 {abort("请在系统中启用豆包输入法");return}
            DispatchQueue.main.asyncAfter(deadline:.now()+0.02){[weak self] in self?.pressWhenReady(u)}
            return
        }
        guard input.press() else {abort("无法触发 Fn");return}
        u.gate.begin(source:.xiaomiBluetooth,deviceUID:VirtualMicrophonePolicy.deviceUID,now:uptime)
        state="正在听写";sessions+=1;reader="等待中"
        if !u.waiting.isEmpty {let saved=u.waiting;u.waiting=[];feed(saved,u)}
        guard queue.first === u else {return}
        poll=Timer(timeInterval:0.04,repeats:true){[weak self] _ in self?.check(u)}
        RunLoop.main.add(poll!,forMode:.common)
        check(u);changed()
    }
    func receive(_ samples:[Int16]){
        guard let u=queue.last,!u.ended else {return}
        u.received+=samples.count
        if queue.first !== u || !input.pressed {
            if u.waiting.count>64000 {abort("排队超时，请重试");return}
            u.waiting.append(contentsOf:samples)
        } else {feed(samples,u)}
    }
    private func feed(_ data:[Int16],_ u:Utterance){
        switch u.gate.append(data,now:uptime){
        case .buffered:break
        case .passThrough:write(data,u)
        case .release(let r):release(r,u)
        }
    }
    private func check(_ u:Utterance){
        guard queue.first === u,u.gate.isWaiting else {return}
        if let r=u.gate.poll(now:uptime,readerOpen:false) {release(r,u);return}
        guard !u.inFlight else {return}
        u.inFlight=true
        probe.async {
            let result=VoiceStartVirtualAudioReader.probeReader(deviceUID:VirtualMicrophonePolicy.deviceUID)
            DispatchQueue.main.async{[weak self] in
                guard let self,self.queue.first === u,u.gate.isWaiting else {return}
                u.inFlight=false
                if let r=u.gate.poll(now:uptime,readerOpen:result){self.release(r,u)}
            }
        }
    }
    private func release(_ r:VoiceStartAudioGateRelease,_ u:Utterance){
        poll?.invalidate()
        reader=r.reason.rawValue
        if !r.samples.isEmpty {write(r.samples,u)}
        if u.ended {drain(u)}
    }
    private func write(_ data:[Int16],_ u:Utterance){
        let n=data.count
        u.pending+=n
        guard u.pending<80000,output.write(data,done:{ [weak self] in
            guard let self,self.queue.first === u else {return}
            u.pending-=n;u.played+=n
            if u.ended && u.pending==0 {self.drain(u)}
        }) else {abort("音频输出中断");return}
    }
    func end(){
        guard let u=queue.last else {return}
        u.ended=true
        if queue.first === u {drain(u)}
    }
    private func drain(_ u:Utterance){
        guard queue.first === u,input.pressed,!u.gate.isWaiting else {return}
        if u.pending>0 {
            limit?.invalidate()
            limit=later(3){[weak self] in
                guard let self,self.queue.first === u else {return}
                self.abort("音频收尾超时")
            }
            return
        }
        guard u.played==u.received else {abort("音频不完整");return}
        poll?.invalidate();limit?.invalidate()
        input.release(immediate:false)
        delivered=u.played
        state=u.played==0 ? "未收到录音" : "已送出 \(u.played/16) 毫秒语音"
        queue.removeFirst()
        if queue.isEmpty {
            idle=later(8){[weak self] in self?.output.close()}
        } else {
            DispatchQueue.main.asyncAfter(deadline:.now()+0.09){[weak self,weak next=queue.first] in
                if let self,let next,self.queue.first === next {self.open()}
            }
        }
        changed()
    }
    func abort(_ reason:String="待命"){
        poll?.invalidate();limit?.invalidate();idle?.invalidate()
        queue.removeAll();output.close();input.release(immediate:true)
        state=reason;changed()
    }
}
