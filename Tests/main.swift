import Foundation
import AppKit

var assertions=0
func check(_ condition: @autoclosure ()->Bool, _ name:String){
    assertions+=1
    guard condition() else {print("FAIL",name);exit(1)}
}
let valid=ATVVCapabilities.parse(Data([11,1,0,2,3,0,120]))
check(valid?.sampleRate==16000,"16k")
check(valid?.frameSize==120,"frame")
check(ATVVCapabilities.parse(Data([11,1,0,0,2,0,120,0,0]))?.selectedCodec==2,"legacy frame")
check(ATVVCapabilities.parse(Data([11]))==nil,"malformed")
check(ATVVProtocol.microphoneOpen(version:256,codec:2)==Data([12,0]),"open")
check(ATVVProtocol.microphoneClose(version:256,sessionID:4)==Data([13,4]),"close")
let decoder=IMAADPCMDecoder()
check(decoder.decode(Data([0x7f]))==[11,-19],"ADPCM")
decoder.reset(predictor:99999,stepIndex:100)
check(decoder.stepIndex==88 && decoder.predictor==32767,"bounds")
var acc=FrameAccumulator()
check(acc.append(Data(repeating:1,count:119),frameSize:120).isEmpty,"split")
check(acc.append(Data(repeating:1,count:121),frameSize:120).count==2,"join")
var gate=VoiceStartAudioGate()
gate.begin(source:.xiaomiBluetooth,deviceUID:"test",now:0)
check(gate.append([1,2],now:0.1) == .buffered,"start")
check(gate.append([3],now:0.15) == .buffered,"buffer")
check(gate.poll(now:0.16,readerOpen:false)==nil,"not opened")
check(gate.poll(now:0.17,readerOpen:true)?.samples==[1,2,3],"in order")
check(gate.append([4],now:0.2) == .passThrough,"next")
gate.begin(source:.xiaomiBluetooth,deviceUID:"test",now:1)
_=gate.append([5],now:1.1)
check(gate.poll(now:2,readerOpen:false)?.samples==[5],"timeout")
gate.begin(source:.xiaomiBluetooth,deviceUID:"test",now:3)
_=gate.append([6],now:3.1)
gate.cancel()
check(gate.poll(now:4,readerOpen:true)==nil,"cancel")
check(RemoteHIDReportParser.usages(reportID:1,data:Data([1,40,0,0,0,0,0]))==[40],"HID")
check(RemoteHIDReportParser.usages(reportID:1,data:Data([0,0,0,0,0,0]))==[],"up")
check(RemoteHIDReportParser.usages(reportID:2,data:Data([40,0]))==nil,"unrelated")
var g=RemoteButtonGestureRecognizer()
_=g.press(.ok,recognizesDoubleClick:true,recognizesLongPress:false)
check(g.release(.ok)==[.scheduleDoubleClickTimeout(.ok)],"wait")
check(g.doubleClickTimedOut(.ok)==[.trigger(.ok,.singleClick)],"single")
_=g.press(.ok,recognizesDoubleClick:true,recognizesLongPress:false)
_=g.release(.ok)
check(g.press(.ok,recognizesDoubleClick:true,recognizesLongPress:false)==[.cancelDoubleClickTimeout(.ok)],"cancel single")
check(g.release(.ok)==[.trigger(.ok,.doubleClick)],"double")
check(g.doubleClickTimedOut(.ok)==[],"no duplicate")
check(Layout.localDefault.binding(.menu).shortcut==nil,"stale shortcut")
check(Layout.localDefault.binding(.ok,.doubleClick).shortcut == Layout.newline,"shift return")
check(Layout.localDefault.binding(.power,.doubleClick).action=="disabled","power")
print("Checks:",assertions)
if CommandLine.arguments.contains("--machine"){
    let profiles=Profile.load(save:false)
    print("Profiles:",profiles.count,"exact mapping match:",profiles.filter{$0.mappings == Layout.localDefault}.count)
    print("Codex:",KeySender.codexURL != nil,"Doubao:",InputMethod.available,"Virtual mic:",VirtualMicrophonePolicy.find() != nil)
    print("RC003 HID services:",RemoteVoiceFunctionMapper.systemServices().count)
    if CommandLine.arguments.contains("--output"){
        let out=Output()
        check(out.prepare(),"Virtual mic route")
        var finished=false
        check(out.write([Int16](repeating:0,count:3200),done:{finished=true}),"silent playback")
        let t=uptime
        while !finished && uptime-t < 3 {RunLoop.main.run(until:Date(timeIntervalSinceNow:0.01))}
        out.close()
        check(finished,"silent drain")
        print("Silent playback complete, ms:",Int((uptime-t)*1000))
    }
}

// Exercise native-key suppression against an in-memory HID service. No system writes.
let oldPower=HIDUsageMapping(source:0x700000066,destination:0x70000006f)
let unrelated=HIDUsageMapping(source:0x7000000e2,destination:0x7000000e3)
let fn=HIDUsageMapping(source:0x70000003e,destination:0xff00000003)
var table=[oldPower,fn,unrelated]
let service=RemoteVoiceMappingService(registryID:123,readMappings:{table},setMappings:{table=$0;return true})
let mock=RemoteNativeKeyMapper(mappings:RemoteNativeKeyMapper.kernelMappings + [HIDUsageMapping(source:fn.source,destination:0)],
    recoveryKey:"test.scratch.neverWritten",serviceProvider:{[service]},bootSession:"test",writeState:{_ in true})
check(mock.prepare(),"native map prepare")
check(table.contains(unrelated),"other mapping preserved")
check(table.contains(HIDUsageMapping(source:oldPower.source,destination:0)),"power suppressed")
check(table.contains(HIDUsageMapping(source:fn.source,destination:0)),"Fn suppressed")
let external=HIDUsageMapping(source:0x70000004f,destination:0x700000050)
table.removeAll{$0.source==external.source};table.append(external)
mock.restore()
check(table.contains(oldPower) && table.contains(fn),"restore original")
check(table.contains(external) && table.contains(unrelated),"retain concurrent change")
check(table.count==4,"no residual mappings")
let refusing=RemoteNativeKeyMapper(recoveryKey:"test.scratch.neverWritten",serviceProvider:{[service]},
    bootSession:"test",writeState:{_ in false})
let before=table
check(!refusing.prepare() && table==before,"no write if unable to save recovery record")
let expected:[UInt16:String]=[0x66:"focusInput",0x52:"arrowUp",0x50:"arrowLeft",0x28:"returnKey",0x4f:"arrowRight",0x51:"arrowDown",0xf1:"deleteBackward",0x80:"volumeUp",0x4a:"openCodex",0x81:"volumeDown",0x65:"disabled",0x35:"focusInput"]
for (code,action) in expected {
    let parsed=RemoteHIDReportParser.usages(reportID:1,data:Data([UInt8(code),0,0,0,0,0]))!
    check(parsed.compactMap { RemoteButton.usages[$0] }.map { Layout.localDefault.binding($0).action } == [action],"action "+action)
}
print("All checks passed:",assertions)

let chatWindow = CGRect(x:100,y:100,width:1250,height:850)
func rank(_ role:String,_ label:String,_ frame:CGRect?=CGRect(x:400,y:810,width:730,height:52),_ enabled:Bool=true,_ editable:Bool=true)->Int {
    ComposerCandidate(role:role,metadata:label,frame:frame,enabled:enabled,editable:editable).score(in:chatWindow) ?? -1
}
check(CodexFocus.handles(.tv,action:"focusInput",bundle:"com.openai.codex"),"TV in Codex")
check(!CodexFocus.handles(.power,action:"focusInput",bundle:"com.openai.codex"),"power unchanged")
check(!CodexFocus.handles(.tv,action:"focusInput",bundle:"com.apple.TextEdit"),"TV in other apps unchanged")
check(!CodexFocus.handles(.tv,action:"disabled",bundle:"com.openai.codex"),"respect disabled")
check(rank("AXTextArea","ProseMirror") > rank("AXTextArea",""),"prefer composer")
check(rank("AXTextArea","")>0,"plain editor")
check(rank("AXTextField","message-input")>0,"message field")
check(rank("AXGroup","ProseMirror")>0,"editable web group")
check(rank("AXGroup","composer",nil,true,false)<0,"not a group wrapper")
check(rank("AXTextField","search")<0,"search box")
check(rank("AXTextField","搜索")<0,"search localized")
check(rank("AXTextArea","xterm terminal")<0,"terminal")
check(rank("AXTextField","AXSecureTextField")<0,"secure field")
check(rank("AXTextArea","monaco")<0,"code editor")
check(rank("AXTextArea","",CGRect(x:120,y:150,width:180,height:65))<0,"sidebar")
check(rank("AXTextArea","composer",CGRect(x:120,y:1500,width:450,height:65))<0,"offscreen")
check(rank("AXTextArea","composer",nil,false)<0,"disabled")
check(rank("AXTextArea","composer",nil)>0,"named lazy editor")
print("Total including TV focus tests:",assertions)

// Mapping tests run without changing production user defaults, hardware or the keyboard.
final class TestDefaults:UserDefaults {
    var store:[String:Any]=[:]
    var reject=false
    override func object(forKey key:String)->Any? {store[key]}
    override func set(_ value:Any?,forKey key:String){store[key]=value}
    override func string(forKey key:String)->String? {store[key] as? String}
    override func data(forKey key:String)->Data? {store[key] as? Data}
    override func removeObject(forKey key:String){store[key]=nil}
    override func synchronize()->Bool {!reject}
}
let memory=TestDefaults()
let devs = ["one","two"].map{Profile(id:$0,model:"rc003",bluetoothIdentifier:UUID(),hidFingerprint:nil,mappings:.localDefault)}
memory.set(devs[0].bluetoothIdentifier!.uuidString,forKey:"peripheral")
let store=MappingStore(profiles:devs,defaults:memory)
var changedLayout=Layout.localDefault
store.onChange={changedLayout=$0}
check(store.layout == Layout.localDefault,"V1 preserved")
let appBinding=Binding(action:"openCustomApplication",bundleID:"com.apple.TextEdit",appName:"TextEdit")
let hotkey=Binding(action:"customShortcut",shortcut:Shortcut(keyCode:8,modifierFlagsRawValue:1048576,keyLabel:"C"))
store.bind(appBinding,.menu,.singleClick)
check(changedLayout.binding(.menu)==appBinding,"app live")
store.bind(hotkey,.menu,.doubleClick)
store.bind(Binding(action:"volumeMute"),.menu,.longPress)
check(store.layout.binding(.menu,.doubleClick)==hotkey,"shortcut")
check(store.layout.binding(.menu,.longPress).action=="volumeMute","hold action")
check(store.layout.binding(.ok,.doubleClick).shortcut==Layout.newline,"other key untouched")
check(store.layout.binding(.tv).action=="focusInput","TV preserved")
let reloaded=MappingStore(profiles:devs,defaults:memory)
check(reloaded.layout==store.layout,"persistence")
store.edit("two")
check(store.layout == Layout.localDefault,"separate layouts")
store.bind(Binding(action:"escape"),.menu,.singleClick)
check(changedLayout.binding(.menu)==appBinding,"inactive does not change live")
store.activate(devs[1].bluetoothIdentifier)
check(changedLayout.binding(.menu).action=="escape","switch device")
store.edit("one")
check(store.layout==reloaded.layout,"first device intact")
memory.reject=true
let previous=store.layout
store.bind(Binding(action:"escape"),.home,.singleClick)
check(store.layout==previous && store.error != nil,"save failure")
memory.reject=false
check(MappingStore(profiles:devs,defaults:memory).layout==previous,"rollback")
let badData=Data([1,2,3])
memory.set(badData,forKey:store.key("two"))
store.edit("two");store.bind(hotkey,.menu,.singleClick)
check(store.error != nil && memory.data(forKey:store.key("two"))==badData,"bad data retained")
let v1Data=try! JSONEncoder().encode(Layout.localDefault)
check(try! JSONDecoder().decode(Layout.self,from:v1Data) == Layout.localDefault,"upgrade")
for key in RemoteButton.usages.values {
    for t in ButtonTrigger.allCases {
        var config=Layout.localDefault
        config.set(hotkey,key,t)
        check(config.binding(key,t)==hotkey,"36 writable slots")
        config.set(appBinding,key,t)
        check(config.binding(key,t)==appBinding,"36 app slots")
        config.set(Binding(action:"disabled"),key,t)
        check(config.binding(key,t).isOff && config.binding(key,t).shortcut==nil,"clear")
    }
}
let engine=GestureEngine(.localDefault)
var events=[Binding]()
engine.fire={_,b in events.append(b)}
func step(_ time:Double){RunLoop.main.run(until:Date(timeIntervalSinceNow:time))}
engine.press(.tv);engine.release(.tv)
check(events.map(\.action)==["focusInput"],"immediate focus")
events=[]
engine.press(.ok);engine.release(.ok);engine.press(.ok);engine.release(.ok)
step(0.31)
check(events.map(\.shortcut)==[Layout.newline],"double only")
events=[]
var test=Layout.localDefault
test.set(Binding(action:"volumeMute"),.ok,.longPress)
test.doubleSeconds=0.08;test.longSeconds=0.3
engine.replace(test)
engine.press(.ok);engine.release(.ok);step(0.14)
check(events.map(\.action)==["returnKey"],"one click")
events=[]
engine.press(.ok);step(0.36);engine.release(.ok);step(0.15)
check(events.map(\.action)==["volumeMute"],"long only")
events=[]
engine.press(.ok);engine.release(.ok);engine.replace(.localDefault);step(0.17)
check(events.isEmpty,"no stale click after remap")
engine.press(.left);step(0.55);engine.release(.left)
let n=events.count
step(0.16)
check(n>=2 && n==events.count,"repeats end")
events=[]
test.set(Binding(action:"openCodex"),.left,.singleClick)
engine.replace(test);engine.press(.left);step(0.55);engine.release(.left)
check(events.count==1 && events.first?.action=="openCodex","never repeat application launch")
test.set(Binding(action:"arrowLeft"),.left,.singleClick)
test.setHold(.pressSingle,.left)
var edges=[Bool]()
engine.arrow={_,down in edges.append(down)}
engine.replace(test);engine.press(.left);engine.reset()
check(edges == [true,false],"release after interruption")
test.set(Binding(action:"arrowRight"),.left,.longPress)
test.setHold(.repeatLong,.left)
events=[];engine.replace(test);engine.press(.left);step(0.51);engine.release(.left)
check(events.count>=2 && events.allSatisfy{$0.action=="arrowRight"},"repeat long action")
check(!test.allows(.repeatSingle,on:.left),"hold conflict")
let allChoices=ActionChoice.all.values
check(allChoices.allSatisfy{$0.key != nil || ActionChoice.media[$0.id] != nil || ["focusInput","openCodex","disabled"].contains($0.id)},"all actions routable")
store.update([.tv]);check(store.selected == .tv && store.down==[.tv],"highlight")
store.locked=true;store.update([.menu]);check(store.selected == .tv && store.down==[.menu],"lock")
print("Complete:",assertions,"checks. Presets:",allChoices.count)

// A clean installation must work without SayAll preferences or any old Mac identifiers.
let portable = TestDefaults()
let dir = URL(fileURLWithPath: "Presets", isDirectory: true)
let fresh = Profile.load(save: true, defaults: portable, directory: dir)
check(fresh.count == 2 && fresh.allSatisfy { $0.bluetoothIdentifier == nil && $0.hidFingerprint == nil }, "portable profiles")
let clean = MappingStore(profiles: fresh, defaults: portable)
check(clean.layout.binding(.power).action == "escape", "first launch Esc")
check(clean.layout.binding(.tv).action == "focusInput", "TV focus")
check(clean.layout.binding(.ok, .doubleClick).shortcut == Layout.newline, "double OK")
let firstRemote = UUID(), secondRemote = UUID()
clean.activate(firstRemote)
clean.bind(Binding(action:"commandCopy"), .menu, .singleClick)
clean.activate(secondRemote)
check(clean.layout.binding(.power).action == "focusInput" && clean.layout.binding(.menu).isOff, "second preset independent")
portable.set(secondRemote.uuidString, forKey:"peripheral")
let restored = Profile.load(save:true, defaults:portable, directory:dir)
check(restored.compactMap(\.bluetoothIdentifier) == [firstRemote,secondRemote], "local pairing order")
let again = MappingStore(profiles:restored, defaults:portable)
check(again.activeID == restored[1].id, "reopen on last remote")
again.activate(firstRemote)
check(again.layout.binding(.menu).action == "commandCopy", "local edits survive restart")
let upgrade = TestDefaults()
upgrade.set(try! JSONEncoder().encode(devs),forKey:"profilesV1")
check(Profile.load(save:true, defaults:upgrade, directory:dir).map(\.id) == devs.map(\.id), "preserve existing profiles")
print("Including clean Mac checks:", assertions)

// Microphone gain uses isolated preferences and deterministic 16 kHz PCM samples.
let audioPrefs = TestDefaults()
let gain = MicrophoneGain(defaults: audioPrefs)
check(gain.label == "+12 dB", "fresh Mac starts at +12 dB")
gain.begin()
check(gain.process([1000, -1000]) == [3981, -3981], "initial audio uses +12 dB")
gain.end()
gain.set(16)
check(MicrophoneGain(defaults: audioPrefs).decibels == 16, "local gain overrides fresh Mac default")
gain.set(0)
check(MicrophoneGain(defaults: audioPrefs).decibels == 0, "explicit original level survives relaunch")
let phrase: [Int16] = [.min, -12000, 1000, 134, 32767, -2000, 25, .max]
func legacyFilter(_ pcm: [Int16]) -> [Int16] {
    var result = pcm
    if pcm.count > 2 {
        for i in 1..<(pcm.count - 1) {
            result[i] = Int16((Int(pcm[i-1]) + 2 * Int(pcm[i]) + Int(pcm[i+1])) >> 2)
        }
    }
    return result
}
gain.begin()
check(gain.process([]).isEmpty && gain.meter.peak == nil, "no phantom samples")
check(gain.process(phrase) == legacyFilter(phrase), "bit-exact original audio at 0 dB")
gain.end()
check(gain.meter.peak == 32768 && gain.meter.peakDB == 0 && !gain.meter.overloaded, "Int16 minimum peak")
gain.set(6)
check(gain.label == "+6 dB" && gain.meter.peak == nil, "label and clear old peak")
check(MicrophoneGain(defaults:audioPrefs).decibels == 6, "restore gain on relaunch")
gain.begin()
check(gain.process([1000,-1000]) == [1995,-1995], "6 dB amplification")
check(gain.process([20000,-20000]) == [.max,.min], "saturate both signs without wrapping")
_ = gain.process([0,0])
gain.end()
check(gain.meter.overloaded && !gain.recording, "remember clipping for utterance")
gain.set(-6)
gain.begin()
check(!gain.meter.overloaded && gain.recording, "new session clears overload")
check(gain.process([1000,-1000]) == [501,-501], "6 dB attenuation")
gain.set(6)
let ramp = gain.process([Int16](repeating:1000,count:240))
check(ramp.count == 240 && ramp[0] < 510 && ramp.last == 1995 && ramp == ramp.sorted(), "smooth live change")
check(gain.process([1000]) == [1995], "settled next frame")
gain.end()
gain.set(80)
check(gain.decibels == 24, "upper bound")
gain.set(-99)
check(gain.decibels == -24, "lower bound")
gain.set(2.7)
check(gain.decibels == 3, "one dB resolution")
gain.set(0)
gain.begin()
check(gain.process(phrase) == legacyFilter(phrase), "reset to 0 dB")
gain.end()
for value in [Double.infinity, -Double.infinity, Double.nan] {
    audioPrefs.set(value, forKey:MicrophoneGain.key)
    check(MicrophoneGain(defaults:audioPrefs).decibels == 0, "reject non-finite preference")
}
check(audioPrefs.store.count == 1, "no audio or meter stored")
for db in -24...24 {
    gain.set(Double(db))
    gain.begin()
    let amplified = gain.process(phrase)
    gain.end()
    let multiplier = pow(10, Double(db)/20)
    let expected = legacyFilter(phrase).map { Int16(clamping: Int((Double($0) * multiplier).rounded())) }
    check(amplified == expected, "gain \(db) dB")
}
print("Total including microphone gain:", assertions)
