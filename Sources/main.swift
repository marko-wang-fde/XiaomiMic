import AppKit
import CoreBluetooth
import ServiceManagement

final class App:NSObject,NSApplicationDelegate,NSMenuDelegate {
    let profiles=Profile.load(save:true)
    lazy var mappings=MappingStore(profiles:profiles)
    lazy var keys=Keys(mappings.layout)
    lazy var editor=MappingWindow(mappings){[weak self] in self?.keys.gestures.reset()}
    lazy var link=RemoteLink(profiles)
    lazy var gainPanel=GainPanel(link.gain)
    let voice=Voice()
    let item=NSStatusBar.system.statusItem(withLength:NSStatusItem.squareLength)
    let menu=NSMenu()
    let workspace=NSWorkspace.shared.notificationCenter
    let login=SMAppService.mainApp
    private var poll:Timer?,pendingRefresh:Timer?
    var running=false,asleep=false,exiting=false
    var askedListen=false,askedAX=false
    private var status=""
    private var lastPermissionCheck=false
    private var permissionPair=""
    let diagnosticURL=FileManager.default.urls(for:.cachesDirectory,in:.userDomainMask)[0]
        .appendingPathComponent("local.xiaomimic.status.json")
    private var original:Bool {!NSRunningApplication.runningApplications(withBundleIdentifier:"com.hd838a.RemoteMic").isEmpty}
    private var granted:Bool {AXIsProcessTrusted() && CGPreflightListenEventAccess()}
    private var stopped:String {asleep ? "休眠中" : (original ? "等待无线麦退出" : "准备连接")}
    func applicationDidFinishLaunching(_ notification:Notification) {
        NSApp.setActivationPolicy(.accessory)
        item.menu=menu;menu.delegate=self
        mappings.onChange = {[weak self] layout in
            self?.keys.gestures.replace(layout)
            self?.redrawSoon()
        }
        keys.preview = {[weak self] in self?.editor.preview == true}
        keys.highlight = {[weak self] pressed in self?.mappings.update(pressed)}
        keys.changed = {[weak self] in self?.redrawSoon()}
        CodexFocus.shared.changed = {[weak self] in self?.redrawSoon()}
        keys.voiceDown = {[weak self] in self?.link.wake()}
        link.gain.changed = {[weak self] in self?.redrawSoon()}
        link.changed = {[weak self] in self?.redrawSoon()}
        link.begin = {[weak self] in
            guard let self,self.running,self.keys.ready else {return false}
            return self.voice.begin()
        }
        link.samples = {[weak self] in self?.voice.receive($0)}
        link.end = {[weak self] in self?.voice.end()}
        link.cancel = {[weak self] in self?.voice.abort()}
        voice.changed = {[weak self] in self?.redrawSoon()}
        workspace.addObserver(self,selector:#selector(sleepNow),name:NSWorkspace.willSleepNotification,object:nil)
        workspace.addObserver(self,selector:#selector(wakeNow),name:NSWorkspace.didWakeNotification,object:nil)
        for n in [NSWorkspace.didLaunchApplicationNotification,NSWorkspace.didTerminateApplicationNotification] {
            workspace.addObserver(self,selector:#selector(otherApp(_:)),name:n,object:nil)
        }
        sync()
        poll=Timer.scheduledTimer(withTimeInterval:2.0,repeats:true){[weak self] timer in
            guard let self else {return}
            if self.running && !self.asleep {
                if self.granted != self.lastPermissionCheck || (self.granted && !self.keys.ready) {
                    self.sync()
                } else if !self.granted { self.permissionStep() }
            } else if !self.asleep && !self.original {self.sync()}
        }
        poll?.tolerance=0.5
    }
    @objc func otherApp(_ note:Notification){
        guard let other=note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
              other.bundleIdentifier=="com.hd838a.RemoteMic" else {return}
        if note.name==NSWorkspace.didLaunchApplicationNotification {stop()}
        DispatchQueue.main.asyncAfter(deadline:.now()+0.65){[weak self] in self?.sync()}
    }
    @objc func sleepNow(){asleep=true;stop()}
    @objc func wakeNow(){
        asleep=false
        DispatchQueue.main.asyncAfter(deadline:.now()+1){[weak self] in self?.sync()}
    }
    private func permissionStep(){
        guard running, CBManager.authorization != .notDetermined else {return}
        let pair=String(CGPreflightListenEventAccess())+String(AXIsProcessTrusted())
        if pair != permissionPair {permissionPair=pair;redrawSoon()}
        if !CGPreflightListenEventAccess() {
            if !askedListen { askedListen=true;_ = CGRequestListenEventAccess() }
        } else if !AXIsProcessTrusted(), !askedAX {
            askedAX=true
            _=AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String:true] as CFDictionary)
        }
    }
    private func sync(){
        guard !exiting,!asleep,!original else {stop();return}
        running=true
        link.start()
        lastPermissionCheck=granted
        if granted {
            keys.start()
            if keys.ready,link.ready {registerOnce()}
        } else {
            keys.stop();voice.abort()
            permissionStep()
        }
        redraw()
    }
    private func registerOnce(){
        guard UserDefaults.standard.object(forKey:"loginConfigured")==nil,
              (login.status == .notRegistered || login.status == .notFound) else {return}
        UserDefaults.standard.set(true,forKey:"loginConfigured")
        do {try login.register()} catch {status="登录启动需手动开启"}
    }
    func stop(){
        running=false
        link.stop();keys.stop();voice.abort()
        redraw()
    }
    func applicationWillTerminate(_ notification:Notification){
        exiting=true;workspace.removeObserver(self);poll?.invalidate()
        stop();pendingRefresh?.invalidate()
        try? FileManager.default.removeItem(at:diagnosticURL)
    }
    func applicationShouldHandleReopen(_ sender:NSApplication,hasVisibleWindows flag:Bool)->Bool {
        if !running || !keys.ready {reconnect()}
        openMapping()
        return true
    }
    @objc func reconnect(){
        guard !voice.active && !link.streaming else {return}
        stop()
        DispatchQueue.main.asyncAfter(deadline:.now()+0.6){[weak self] in self?.sync()}
    }
    private func redrawSoon(){
        guard !exiting,pendingRefresh?.isValid != true else {return}
        pendingRefresh=later(0.06){[weak self] in self?.pendingRefresh=nil;self?.redraw()}
    }
    private func redraw(){
        let connected=running && link.ready && keys.ready
        if connected {registerOnce()}
        if link.ready {mappings.activate(link.identifier)}
        if mappings.connected != connected {mappings.connected=connected}
        if mappings.battery != link.battery {mappings.battery=link.battery}
        if mappings.speaking != link.streaming {mappings.speaking=link.streaming}
        let speaking=voice.active
        if let b=item.button,let image=NSImage(named:"StatusTemplate") {
            image.isTemplate=true;image.size=NSSize(width:18,height:18);b.image=image
            b.contentTintColor=speaking ? .systemGreen : nil
            b.alphaValue=connected ? 1:0.55
            b.toolTip="小米麦 · "+(speaking ? voice.state : (running ? link.state+" · "+keys.state : stopped))
            b.setAccessibilityLabel("小米麦")
        }
        let snapshot:[String:Any]=["pid":ProcessInfo.processInfo.processIdentifier,
            "bluetooth":running ? link.state:stopped,"battery":link.battery ?? -1,
            "ready":connected,"hid":keys.state,"accessibility":AXIsProcessTrusted(),
            "inputMonitoring":CGPreflightListenEventAccess(),"profiles":profiles.count,
            "tvFocus":CodexFocus.shared.result,"tvCount":CodexFocus.shared.count,"keyCount":keys.count,"sessions":voice.sessions,"lastPlayedSamples":voice.delivered,
            "microphoneGainDB":link.gain.decibels,
            "reader":voice.reader,"voice":voice.state,"login":login.status.rawValue,
            "doubao":InputMethod.available,"driver":VirtualMicrophonePolicy.find() != nil]
        if let data=try? JSONSerialization.data(withJSONObject:snapshot,options:[.sortedKeys]){
            try? data.write(to:diagnosticURL,options:.atomic)
        }
    }
    @discardableResult private func row(_ title:String,_ action:Selector?=nil,_ key:String="")->NSMenuItem {
        let r=menu.addItem(withTitle:title,action:action,keyEquivalent:key)
        r.target=self
        return r
    }
    func menuNeedsUpdate(_ m:NSMenu){
        m.removeAllItems();m.autoenablesItems=false
        let title=row("小米麦")
        title.attributedTitle=NSAttributedString(string:"小米麦",attributes:[.font:NSFont.boldSystemFont(ofSize:14)])
        row(running ? link.state:stopped).isEnabled=false
        if let b=link.battery {row("电量  \(b)%").isEnabled=false}
        if running {row(voice.active ? "正在听写…" : "按键 · "+keys.state).isEnabled=false}
        m.addItem(.separator())
        if !CGPreflightListenEventAccess(){row("允许输入监控…",#selector(privacy)).representedObject="ListenEvent"}
        if !AXIsProcessTrusted(){row("允许辅助功能…",#selector(privacy)).representedObject="Accessibility"}
        if CBManager.authorization == .denied {row("允许蓝牙…",#selector(privacy)).representedObject="Bluetooth"}
        if !InputMethod.available {row("未启用豆包输入法").isEnabled=false}
        if VirtualMicrophonePolicy.find()==nil {row("未找到 MiRemoteV 2ch").isEnabled=false}
        row("话筒增益  "+link.gain.label+"…",#selector(openGain))
        row("按键映射…",#selector(openMapping),",")
        row("重新连接",#selector(reconnect)).isEnabled = !original && !voice.active && !link.streaming
        let loginRow=row(login.status == .requiresApproval ? "允许登录时启动…" : "登录时启动",#selector(toggleLogin))
        loginRow.state=login.status == .enabled ? .on:.off
        row("连接诊断…",#selector(diagnostics))
        m.addItem(.separator())
        row("退出小米麦",#selector(quit),"q")
    }
    @objc private func openGain(){gainPanel.show()}
    @objc private func openMapping(){editor.show()}
    @objc private func privacy(_ sender:NSMenuItem){
        if let target=sender.representedObject as? String,let url=URL(string:"x-apple.systempreferences:com.apple.preference.security?Privacy_"+target){
            NSWorkspace.shared.open(url)
        }
    }
    @objc private func toggleLogin(){
        do {
            if login.status == .requiresApproval {SMAppService.openSystemSettingsLoginItems();return}
            if login.status == .enabled {try login.unregister()} else {try login.register()}
            UserDefaults.standard.set(true,forKey:"loginConfigured");status=""
        } catch {status="请在系统设置的登录项中检查小米麦";SMAppService.openSystemSettingsLoginItems()}
        redraw()
    }
    @objc private func diagnostics(){
        let a=NSAlert()
        a.messageText="小米麦 · 连接诊断"
        let lines:[String]=[running ? link.state:stopped,"遥控器按键 · "+keys.state,
            "按键配置 · \(profiles.count) 份    已按键 \(keys.count) 次",
            "输入监控 · "+(CGPreflightListenEventAccess() ? "已允许":"未允许"),
            "辅助功能 · "+(AXIsProcessTrusted() ? "已允许":"未允许"),
            "豆包输入法 · "+(InputMethod.available ? "可用":"请先启用"),
            "MiRemoteV 2ch · "+(VirtualMicrophonePolicy.find() != nil ? "可用":"未找到"),
            "话筒增益 · "+link.gain.label,
            "TV 键 · "+CodexFocus.shared.result,"语音 · "+voice.state,"本次运行听写 \(voice.sessions) 次",status,
            "如授权后按键仍未连接，请退出并重新打开小米麦。"]
        a.informativeText=lines.filter{!$0.isEmpty}.joined(separator:"\n")
        NSApp.activate(ignoringOtherApps:true);a.runModal()
    }
    @objc private func quit(){NSApp.terminate(nil)}
}

let application=NSApplication.shared
let delegate=App()
application.delegate=delegate
application.run()
