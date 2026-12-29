import AppKit
import Carbon
import IOKit.hid

// Xiaomi RC003 only. Usage table and parser from SayAll RemoteButtons.swift.
enum RemoteButton: String, Codable {
    case power, up, left, ok, right, down, back, home, menu, tv
    case volumeUp = "volume_up", volumeDown = "volume_down"
    static let usages: [UInt16: Self] = [0x66:.power, 0x52:.up, 0x50:.left, 0x28:.ok,
        0x4f:.right, 0x51:.down, 0xf1:.back, 0x80:.volumeUp, 0x4a:.home, 0x81:.volumeDown,
        0x65:.menu, 0x35:.tv]
}
enum ButtonTrigger:String { case singleClick, doubleClick, longPress }
enum RemoteHIDReportParser {
    static func usages(reportID: UInt32, data: Data) -> Set<UInt16>? {
        guard reportID == 1 else { return nil }
        var bytes = Array(data)
        if bytes.count == 7, bytes.first == UInt8(reportID) {
            bytes.removeFirst()
        }
        guard !bytes.isEmpty, bytes.count.isMultiple(of: 2) else { return nil }

        var result = Set<UInt16>()
        for index in stride(from: 0, to: bytes.count, by: 2) {
            let usage = UInt16(bytes[index]) | UInt16(bytes[index + 1]) << 8
            if usage != 0 { result.insert(usage) }
        }
        return result
    }
}

struct Shortcut: Codable, Equatable {
    let keyCode: UInt16
    let modifierFlagsRawValue: UInt64
    let keyLabel: String?
}
struct Binding: Codable, Equatable {
    let action: String
    var shortcut: Shortcut?
    var bundleID:String?
    var appName:String?
}
struct Layout: Codable, Equatable {
    var buttonBindings:[String:String]
    var buttonShortcuts:[String:Shortcut]
    var secondaryButtonBindings:[String:[String:Binding]]
    var apps:[String:Binding]?
    var holds:[String:HoldMode]?
    var doubleSeconds:Double?
    var longSeconds:Double?
    func binding(_ b:RemoteButton,_ t:ButtonTrigger = .singleClick) -> Binding {
        if t == .singleClick {
            let action = buttonBindings[b.rawValue] ?? "disabled"
            if action=="openCustomApplication",let app=apps?[b.rawValue] {return app}
            return Binding(action:action,shortcut:action == "customShortcut" ? buttonShortcuts[b.rawValue] : nil)
        }
        return secondaryButtonBindings[b.rawValue]?[t.rawValue] ?? Binding(action:"disabled")
    }
    static let localDefault = Layout(buttonBindings:["up":"arrowUp","left":"arrowLeft","right":"arrowRight",
        "down":"arrowDown","power":"focusInput","tv":"focusInput","home":"openCodex","menu":"disabled",
        "back":"deleteBackward","ok":"returnKey","volume_up":"volumeUp","volume_down":"volumeDown"],
        buttonShortcuts:["menu":newline],
        secondaryButtonBindings:["ok":["doubleClick":Binding(action:"customShortcut",shortcut:newline)],
            "menu":["longPress":Binding(action:"disabled")],"power":["doubleClick":Binding(action:"disabled")]])
    static let newline = Shortcut(keyCode:36,modifierFlagsRawValue:131072,keyLabel:"Return")
}
struct Profile: Codable {
    let id:String
    let model:String
    var bluetoothIdentifier:UUID?
    let hidFingerprint:String?
    let mappings:Layout
    static func portableProfiles(in directory: URL) throws -> [Profile] {
        try (1...2).map { index in
            let name = "RC003-\(index)"
            let data = try Data(contentsOf: directory.appendingPathComponent(name + ".json"))
            let layout = try JSONDecoder().decode(Layout.self, from: data)
            guard RemoteButton.usages.values.allSatisfy({ key in
                layout.buttonBindings[key.rawValue] != nil &&
                ButtonTrigger.allCases.allSatisfy { layout.binding(key, $0).valid }
            }) else { throw CocoaError(.fileReadCorruptFile) }
            return Profile(id: "portable-" + name, model: "rc003", bluetoothIdentifier: nil,
                           hidFingerprint: nil, mappings: layout)
        }
    }
    static func load(save: Bool, defaults: UserDefaults = .standard,
                     directory: URL? = Bundle.main.resourceURL?.appendingPathComponent("Presets")) -> [Profile] {
        if let data = defaults.data(forKey:"profilesV1"),
           let profiles = try? JSONDecoder().decode([Profile].self,from:data), !profiles.isEmpty { return profiles }
        // Pack only layouts. New Macs allocate identifiers locally, in connection order.
        if let directory, let presets = try? portableProfiles(in: directory) {
            if save, defaults.data(forKey:"profilesV1") == nil,
               let data = try? JSONEncoder().encode(presets) {
                defaults.set(data, forKey:"profilesV1")
            }
            return presets
        }
        let original = defaults.persistentDomain(forName:"com.hd838a.RemoteMic") ?? [:]
        guard let data = original["remoteDeviceProfiles"] as? Data,
              let all = try? JSONDecoder().decode([Profile].self,from:data) else { return [] }
        let selected = original["selectedRemoteProfileID"] as? String
        let profiles = all.filter{$0.model == "rc003"}.sorted{$0.id == selected && $1.id != selected}
        if save, defaults.data(forKey:"profilesV1") == nil, !profiles.isEmpty, let copy = try? JSONEncoder().encode(profiles) {
            defaults.set(copy,forKey:"profilesV1")
        }
        return profiles
    }
}

func later(_ seconds:Double, _ block:@escaping ()->Void) -> Timer {
    let t = Timer(timeInterval:seconds,repeats:false){ _ in block() }
    RunLoop.main.add(t,forMode:.common)
    return t
}
enum KeySender {
    @discardableResult static func edge(_ code:CGKeyCode,_ down:Bool,_ flags:CGEventFlags) -> Bool {
        guard let src = CGEventSource(stateID:.hidSystemState),
              let e = CGEvent(keyboardEventSource:src,virtualKey:code,keyDown:down) else { return false }
        e.flags = flags
        e.setIntegerValueField(.eventSourceUserData,value:NativeFilter.marker)
        e.post(tap:.cghidEventTap)
        return true
    }
    static func tap(_ key:CGKeyCode,_ flags:CGEventFlags = []) {
        if edge(key,true,flags) { edge(key,false,flags) }
    }
    static let codex = "com.openai.codex"
    static var codexURL:URL? { NSWorkspace.shared.urlForApplication(withBundleIdentifier:codex) }
    static func run(_ b: Binding) {
        guard AXIsProcessTrusted() else { return }
        if let item=ActionChoice.all[b.action],let key=item.key {
            tap(key,item.flags);return
        }
        switch b.action {
        case "customShortcut":
            if let k=b.shortcut { tap(k.keyCode,CGEventFlags(rawValue:k.modifierFlagsRawValue)) }
        case "openCustomApplication":
            if let id=b.bundleID,let url=NSWorkspace.shared.urlForApplication(withBundleIdentifier:id) {
                NSWorkspace.shared.openApplication(at:url,configuration:.init())
            } else {NSSound.beep()}
        case "openCodex":
            if let url=codexURL { NSWorkspace.shared.openApplication(at:url,configuration:.init()) }
        case "focusInput": focus()
        case "volumeUp","volumeDown","volumeMute","playPause","mediaPrevious","mediaNext":
            guard let type=ActionChoice.media[b.action] else {return}
            for state in [0xa00,0xb00] {
                let event = NSEvent.otherEvent(with:.systemDefined,location:.zero,modifierFlags:[],
                    timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:0,context:nil,subtype:8,
                    data1:(type << 16) | state,data2:-1)?.cgEvent
                event?.setIntegerValueField(.eventSourceUserData,value:NativeFilter.marker)
                event?.post(tap:.cghidEventTap)
            }
        default: break
        }
    }
    // Only inspect accessibility roles and geometry in the current window. Never read text.
    static func focus() {
        guard let app=NSWorkspace.shared.frontmostApplication else { return }
        let pid=app.processIdentifier
        DispatchQueue.global(qos:.userInitiated).async {
            let target=AXUIElementCreateApplication(pid)
            AXUIElementSetMessagingTimeout(target,0.15)
            func attr(_ e:AXUIElement,_ key:String) -> CFTypeRef? {
                var value:CFTypeRef?
                guard AXUIElementCopyAttributeValue(e,key as CFString,&value) == .success else {return nil}
                return value
            }
            guard let window=attr(target,kAXFocusedWindowAttribute) else {return}
            var queue=[window as! AXUIElement]
            var best:AXUIElement?
            var score = -Double.infinity
            let start=ProcessInfo.processInfo.systemUptime
            var i=0
            while i<queue.count && i<1200 && ProcessInfo.processInfo.systemUptime-start < 0.9 {
                let e=queue[i]; i+=1
                let role=attr(e,kAXRoleAttribute) as? String
                if role == kAXTextAreaRole || role == kAXTextFieldRole || role == kAXComboBoxRole {
                    guard attr(e,kAXSubroleAttribute) as? String != "AXSecureTextField",
                          attr(e,kAXEnabledAttribute) as? Bool != false else {continue}
                    var p=CGPoint.zero
                    if let pos=attr(e,kAXPositionAttribute), CFGetTypeID(pos) == AXValueGetTypeID() {
                        AXValueGetValue(pos as! AXValue,.cgPoint,&p)
                    }
                    let rank=p.y + (role == kAXTextAreaRole ? 1500 : 0)
                    if rank>score {score=rank; best=e}
                } else if let children=attr(e,kAXChildrenAttribute) as? [AXUIElement] {
                    queue.append(contentsOf:children.prefix(max(0,1200-queue.count)))
                }
            }
            guard let best, NSWorkspace.shared.frontmostApplication?.processIdentifier == pid else {return}
            AXUIElementSetAttributeValue(best,kAXFocusedAttribute as CFString,kCFBooleanTrue)
        }
    }
}

final class Keys {
    let gestures:GestureEngine
    var preview:()->Bool = {false}
    var highlight:(Set<RemoteButton>)->Void = {_ in}
    var count=0
    var voiceDown:()->Void = {}
    var changed:()->Void = {}
    private var held=Set<UInt16>()
    private let mapper=RemoteNativeKeyMapper(mappings:RemoteNativeKeyMapper.kernelMappings + [
        HIDUsageMapping(source:0x70000003e,destination:0)],recoveryKey:"rc003.restore.v1")
    private var manager:IOHIDManager?
    private var devices = [ObjectIdentifier:IOHIDDevice]()
    private var exclusive = Set<ObjectIdentifier>()
    private var filter = NativeFilter()
    private(set) var state="等待授权"
    var ready:Bool {manager != nil && !devices.isEmpty}
    init(_ layout:Layout) {
        gestures=GestureEngine(layout)
        gestures.fire={ [weak self] key,action in
            guard let self,!self.preview() else {return}
            if let app=NSWorkspace.shared.frontmostApplication,
               CodexFocus.handles(key,action:action.action,bundle:app.bundleIdentifier) {
                CodexFocus.shared.start(app)
            } else { KeySender.run(action) }
        }
        gestures.arrow={code,down in
            KeySender.edge(code,down,[.maskSecondaryFn,.maskNumericPad])
        }
    }
    func start() {
        guard manager == nil, AXIsProcessTrusted(),CGPreflightListenEventAccess() else {return}
        let m=IOHIDManagerCreate(kCFAllocatorDefault,0)
        IOHIDManagerSetDeviceMatching(m,[kIOHIDVendorIDKey:0x2717,kIOHIDProductIDKey:0x32b8] as CFDictionary)
        let ctx=Unmanaged.passUnretained(self).toOpaque()
        IOHIDManagerRegisterDeviceMatchingCallback(m,{c,_,_,device in
            guard let c else {return}
            let k=Unmanaged<Keys>.fromOpaque(c).takeUnretainedValue()
            k.attach(device)
        },ctx)
        IOHIDManagerRegisterDeviceRemovalCallback(m,{c,_,_,device in
            guard let c else {return}
            let k=Unmanaged<Keys>.fromOpaque(c).takeUnretainedValue()
            k.devices.removeValue(forKey:ObjectIdentifier(device))
            k.exclusive.remove(ObjectIdentifier(device))
            k.reset()
            if k.devices.isEmpty { k.state="等待遥控器"; k.filter.stop() }
            k.changed()
        },ctx)
        IOHIDManagerRegisterInputReportCallback(m,{c,result,_,_,rid,bytes,n in
            guard let c,result == kIOReturnSuccess,n>0,n<=64,
                  let u=RemoteHIDReportParser.usages(reportID:rid,data:Data(bytes:bytes,count:n)) else {return}
            Unmanaged<Keys>.fromOpaque(c).takeUnretainedValue().process(u)
        },ctx)
        manager=m
        state="等待遥控器"
        IOHIDManagerScheduleWithRunLoop(m,CFRunLoopGetMain(),CFRunLoopMode.commonModes.rawValue)
        let result=IOHIDManagerOpen(m,0)
        if result != kIOReturnSuccess { state="等待设备 · "+String(result) }
        changed()
    }
    private func attach(_ device:IOHIDDevice) {
        guard manager != nil else {return}
        let id=ObjectIdentifier(device)
        guard devices[id]==nil else {return}
        let protected=mapper.prepare()
        let result=IOHIDDeviceOpen(device,IOOptionBits(kIOHIDOptionsTypeSeizeDevice))
        if result==kIOReturnSuccess {
            exclusive.insert(id)
            state="已连接 · 独占"
        } else {
            let status=IOHIDDeviceOpen(device,0)
            guard status == kIOReturnSuccess,protected,filter.start() else {
                if status == kIOReturnSuccess {IOHIDDeviceClose(device,0)}
                state="按键未就绪 · "+String(status)+(protected ? "":" · 保护失败")
                if devices.isEmpty {mapper.restore()}
                changed();return
            }
            state="已连接 · 兼容模式"
        }
        devices[id]=device
        changed()
    }
    private func process(_ now:Set<UInt16>) {
        guard ready else {return}
        let presses=now.subtracting(held), releases=held.subtracting(now)
        filter.arm(presses.union(releases))
        held=now
        if presses.contains(0x3e) || presses.contains(0x0c) {voiceDown()}
        let display=Set(now.compactMap{RemoteButton.usages[$0]})
        highlight(display)
        for code in releases {
            if let key=RemoteButton.usages[code] {gestures.release(key)}
        }
        for code in presses {
            guard let key=RemoteButton.usages[code] else {continue}
            count+=1
            if !preview() {gestures.press(key)}
        }
        changed()
    }
    private func reset() {
        gestures.reset();held.removeAll();highlight([])
    }
    func stop() {
        CodexFocus.shared.cancel()
        reset()
        if let m=manager {
            manager=nil
            IOHIDManagerUnscheduleFromRunLoop(m,CFRunLoopGetMain(),CFRunLoopMode.commonModes.rawValue)
            filter.stop()
            for (id,d) in devices {
                IOHIDDeviceClose(d,exclusive.contains(id) ? IOOptionBits(kIOHIDOptionsTypeSeizeDevice) : 0)
            }
            mapper.restore()
            IOHIDManagerClose(m,0)
        }
        devices.removeAll(); exclusive.removeAll(); state="未连接"
    }
}
