// RC003 transport adapted from SayAll XiaomiBluetoothBridge.swift. Main queue only.
import CoreBluetooth
import Foundation

final class RemoteLink:NSObject,CBCentralManagerDelegate,CBPeripheralDelegate {
    private let service=CBUUID(string:ATVVProtocol.serviceUUID)
    private let txID=CBUUID(string:ATVVProtocol.transmitUUID)
    private let audioID=CBUUID(string:ATVVProtocol.audioUUID)
    private let ctrlID=CBUUID(string:ATVVProtocol.controlUUID)
    private let batteryID=CBUUID(string:"180F")
    private let levelID=CBUUID(string:"2A19")
    private var manager:CBCentralManager?
    private var remote:CBPeripheral?
    var identifier:UUID? { remote?.identifier }
    private var tx:CBCharacteristic?
    private var audio:CBCharacteristic?
    private var control:CBCharacteristic?
    private var caps:ATVVCapabilities?
    private var deadline:Timer?, retry:Timer?, watchdog:Timer?, refresh:Timer?
    private var requested=false, mic=false, session:UInt8=0
    let gain = MicrophoneGain()
    private var decoder=IMAADPCMDecoder()
    private var accumulator=FrameAccumulator()
    private var round=0
    private var lastEnd = -100.0
    private var lastAudio = -100.0
    private let known:[UUID]
    private(set) var streaming=false
    private(set) var state="未连接" {didSet{changed()}}
    private(set) var battery:Int? {didSet{changed()}}
    var ready:Bool {caps != nil}
    var changed:()->Void = {}
    var begin:()->Bool = {false}
    var samples:([Int16])->Void = {_ in}
    var end:()->Void = {}
    var cancel:()->Void = {}
    init(_ profiles:[Profile]) {
        known=profiles.compactMap(\.bluetoothIdentifier)
    }
    func start(){
        guard manager == nil else {return}
        state="等待蓝牙"
        manager=CBCentralManager(delegate:self,queue:.main)
    }
    func stop(){
        if streaming || mic {sendClose()}
        clear()
        manager?.delegate=nil; manager=nil
        round=0; state="未连接"
    }
    private func clear(){
        [deadline,retry,watchdog,refresh].forEach{$0?.invalidate()}
        deadline=nil;retry=nil;watchdog=nil;refresh=nil
        if manager?.state == .poweredOn {
            manager?.stopScan()
            if let remote {manager?.cancelPeripheralConnection(remote)}
        }
        remote?.delegate=nil; remote=nil; tx=nil;audio=nil;control=nil;caps=nil
        gain.end()
        mic=false;streaming=false;requested=false;session=0;lastEnd = -100
        decoder.reset();accumulator.reset();cancel()
        if battery != nil {battery=nil}
    }
    func centralManagerDidUpdateState(_ central:CBCentralManager){
        guard central === manager else {return}
        clear()
        switch central.state {
        case .poweredOn: search()
        case .unauthorized: state="请允许蓝牙权限"
        case .poweredOff: state="蓝牙已关闭"
        default: state="蓝牙尚未就绪"
        }
    }
    func wake(){
        guard !ready, manager?.state == .poweredOn,remote == nil else {return}
        retry?.invalidate();deadline?.invalidate()
        search()
    }
    private func search(){
        guard let m=manager,m.state == .poweredOn,remote == nil else {return}
        m.stopScan()
        let remembered=UserDefaults.standard.string(forKey:"peripheral").flatMap(UUID.init(uuidString:))
        let ids=([remembered].compactMap{$0}+known).reduce(into:[UUID]()){if !$0.contains($1){$0.append($1)}}
        let connected=m.retrieveConnectedPeripherals(withServices:[service])
        if let p=ids.compactMap({id in connected.first{$0.identifier==id}}).first ?? connected.first(where:matches) {
            connect(p);return
        }
        if !ids.isEmpty,round % 3 != 2 {
            let candidates=m.retrievePeripherals(withIdentifiers:ids)
            if let p=candidates.first(where:{$0.identifier==ids[(round%3)%ids.count]}) {
                connect(p);return
            }
        }
        state="搜索遥控器 · 请按方向键唤醒"
        m.scanForPeripherals(withServices:nil,options:[CBCentralManagerScanOptionAllowDuplicatesKey:false])
        timeout(10)
    }
    private func matches(_ p:CBPeripheral)->Bool {
        let name=(p.name ?? "").trimmingCharacters(in:.whitespacesAndNewlines).lowercased()
        return known.contains(p.identifier) || ["mi rc","xiaomi bluetooth remote 2 pro","小米蓝牙语音遥控器","rc003"].contains(name)
    }
    func centralManager(_ central:CBCentralManager,didDiscover p:CBPeripheral,advertisementData:[String:Any],rssi:NSNumber){
        guard central === manager,remote == nil, matches(p) else {return}
        // Only automatically connect to remotes already paired with this Mac.
        guard known.contains(p.identifier) || p.state == .connected ||
              p.identifier.uuidString == UserDefaults.standard.string(forKey:"peripheral") else {return}
        connect(p)
    }
    private func connect(_ p:CBPeripheral){
        manager?.stopScan()
        remote=p;p.delegate=self
        state="正在连接"
        manager?.connect(p,options:nil)
        timeout(9)
    }
    private func timeout(_ delay:Double) {
        deadline?.invalidate()
        deadline=later(delay){[weak self] in self?.fail("等待遥控器唤醒")}
    }
    private func fail(_ message:String){
        clear(); state=message
        round+=1
        guard manager?.state == .poweredOn else {return}
        retry=later(min(24,1.5*Double(round))){[weak self] in self?.search()}
    }
    func centralManager(_ central:CBCentralManager,didFailToConnect p:CBPeripheral,error:Error?){
        if central === manager,p === remote {fail("正在重连")}
    }
    func centralManager(_ central:CBCentralManager,didDisconnectPeripheral p:CBPeripheral,error:Error?){
        if central === manager,p === remote,p.state == .disconnected {fail("遥控器已断开 · 等待重连")}
    }
    func centralManager(_ central:CBCentralManager,didConnect p:CBPeripheral){
        guard central === manager,p === remote else {return}
        timeout(10);state="正在初始化语音"
        p.discoverServices([service,batteryID])
    }
    func peripheral(_ p:CBPeripheral,didDiscoverServices error:Error?){
        guard p === remote else {return}
        guard error == nil, let voice=p.services?.first(where:{$0.uuid==service}) else {fail("未找到语音服务");return}
        p.discoverCharacteristics([txID,ctrlID,audioID],for:voice)
        if let b=p.services?.first(where:{$0.uuid==batteryID}) {p.discoverCharacteristics([levelID],for:b)}
    }
    func peripheral(_ p:CBPeripheral,didDiscoverCharacteristicsFor s:CBService,error:Error?){
        guard p === remote else {return}
        if s.uuid==batteryID,let b=s.characteristics?.first(where:{$0.uuid==levelID}){
            if b.properties.contains(.read) {p.readValue(for:b)}
            if b.properties.contains(.notify) {p.setNotifyValue(true,for:b)}
            else if b.properties.contains(.read) {
                refresh=Timer.scheduledTimer(withTimeInterval:900,repeats:true){[weak p] _ in p?.readValue(for:b)}
            }
            return
        }
        guard s.uuid==service else {return}
        let all=s.characteristics ?? []
        tx=all.first{$0.uuid==txID};audio=all.first{$0.uuid==audioID};control=all.first{$0.uuid==ctrlID}
        guard let audio,let control,tx != nil else {fail("遥控器语音通道不完整");return}
        for c in [audio,control] where !c.isNotifying {p.setNotifyValue(true,for:c)}
        negotiate()
    }
    func peripheral(_ p:CBPeripheral,didUpdateNotificationStateFor c:CBCharacteristic,error:Error?){
        guard p === remote,c === audio || c === control else {return}
        guard error == nil,c.isNotifying else {fail("无法订阅语音");return}
        negotiate()
    }
    func peripheralIsReady(toSendWriteWithoutResponse p:CBPeripheral){ if p === remote {negotiate()} }
    private func negotiate(){
        if !requested, audio?.isNotifying == true,control?.isNotifying == true {
            requested=send(ATVVProtocol.getCapabilitiesV10)
        }
    }
    @discardableResult private func send(_ data:Data)->Bool {
        guard let p=remote,p.state == .connected,let tx else {return false}
        let fast=tx.properties.contains(.writeWithoutResponse)
        guard !fast || p.canSendWriteWithoutResponse else {return false}
        p.writeValue(data,for:tx,type:fast ? .withoutResponse : .withResponse)
        return true
    }
    private func sendClose(){
        if let caps {send(ATVVProtocol.microphoneClose(version:caps.version,sessionID:session))}
    }
    func peripheral(_ p:CBPeripheral,didUpdateValueFor c:CBCharacteristic,error:Error?){
        guard p === remote,error==nil,let data=c.value,!data.isEmpty else {return}
        if c.uuid==levelID,let v=data.first,v<=100 {battery=Int(v);return}
        if c === control {receive(Array(data));return}
        guard c === audio,let caps else {return}
        if !streaming {
            guard uptime-lastEnd>0.30, startStream() else {return}
        }
        lastAudio=uptime
        for frame in accumulator.append(data,frameSize:caps.frameSize){
            samples(gain.process(decoder.decode(frame)))
        }
    }
    private func receive(_ b:[UInt8]){
        if b[0]==0x0b, requested,!ready {
            guard let cap=ATVVCapabilities.parse(Data(b)),cap.sampleRate==16000,cap.frameSize<=2048 else {
                fail("需要 16 kHz 语音协议");return
            }
            caps=cap;deadline?.invalidate();round=0
            UserDefaults.standard.set(remote?.identifier.uuidString,forKey:"peripheral")
            state="小米遥控器 2 Pro · 已连接"
            return
        }
        guard let caps else {return}
        switch b[0] {
        case 8:
            if !streaming && !mic {
                mic=send(ATVVProtocol.microphoneOpen(version:caps.version,codec:caps.selectedCodec))
                if mic {timeout(3)}
            }
        case 4:
            guard b.count < 3 || b[2]==2 else {fail("不支持此采样率");return}
            session=b.count>3 ? b[3] : 0
            if !streaming {_=startStream()}
        case 0:
            deadline?.invalidate();mic=false
            if streaming {finish()}
        case 10:
            if b.count>=7, streaming {
                accumulator.reset()
                decoder.reset(predictor:Int(Int16(bitPattern:UInt16(b[4])<<8 | UInt16(b[5]))),stepIndex:Int(b[6]))
            }
        default:break
        }
    }
    private func startStream()->Bool {
        deadline?.invalidate()
        guard begin() else {sendClose();mic=false;lastEnd=uptime;return false}
        gain.begin()
        accumulator.reset();decoder.reset();streaming=true;lastAudio=uptime
        watchdog=Timer.scheduledTimer(withTimeInterval:0.5,repeats:true){[weak self] _ in
            guard let self, self.streaming, uptime-self.lastAudio>2.5 else {return}
            self.sendClose(); self.finish()
        }
        changed()
        return true
    }
    private func finish(){
        gain.end()
        streaming=false;mic=false;lastEnd=uptime;watchdog?.invalidate();watchdog=nil
        end();changed()
    }
}
var uptime:Double {ProcessInfo.processInfo.systemUptime}
