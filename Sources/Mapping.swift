import AppKit
import Combine

extension RemoteButton {
    var name:String {
        switch self {
        case .power: return "电源键"
        case .up: return "上键"
        case .left: return "左键"
        case .right: return "右键"
        case .down: return "下键"
        case .ok: return "确定键"
        case .home: return "主页键"
        case .menu: return "菜单键"
        case .back: return "返回键"
        case .tv: return "TV 键"
        case .volumeUp: return "音量 +"
        case .volumeDown: return "音量 −"
        }
    }
    var systemImage:String {
        switch self {
        case .power: return "power"
        case .up: return "chevron.up"
        case .left: return "chevron.left"
        case .right: return "chevron.right"
        case .down: return "chevron.down"
        case .ok: return "circle"
        case .home: return "house"
        case .menu: return "line.3.horizontal"
        case .back: return "arrow.uturn.backward"
        case .tv: return "tv"
        case .volumeUp: return "speaker.plus"
        case .volumeDown: return "speaker.minus"
        }
    }
    static let repeatDefaults:Set<Self> = [.up,.down,.left,.right,.back,.volumeUp,.volumeDown]
}
extension ButtonTrigger:CaseIterable,Identifiable {
    static var allCases:[ButtonTrigger] { [.singleClick,.doubleClick,.longPress] }
    var id:String {rawValue}
    var name:String {
        switch self {
        case .singleClick: return "单击"
        case .doubleClick: return "双击"
        case .longPress: return "长按"
        }
    }
}
struct ActionChoice: Identifiable {
    let id:String
    let name:String
    var key:UInt16?
    var flags:CGEventFlags
    init(_ id:String,_ name:String,_ key:UInt16?=nil,_ flags:CGEventFlags=[]){
        self.id=id; self.name=name; self.key=key; self.flags=flags
    }
    static let categories:[(String,[Self])] = [
        ("常用",[.init("disabled","无动作"),.init("focusInput","聚焦输入框"),.init("openCodex","打开 Codex"),
                 .init("returnKey","回车",36),.init("shiftReturn","换行 ⇧↩",36,.maskShift),.init("commandReturn","⌘ 回车",36,.maskCommand),
                 .init("deleteBackward","退格",51),.init("escape","退出 Esc",53),.init("space","空格",49),.init("tab","制表 Tab",48),
                 .init("arrowUp","↑",126,[.maskSecondaryFn,.maskNumericPad]),.init("arrowDown","↓",125,[.maskSecondaryFn,.maskNumericPad]),
                 .init("arrowLeft","←",123,[.maskSecondaryFn,.maskNumericPad]),.init("arrowRight","→",124,[.maskSecondaryFn,.maskNumericPad])]),
        ("编辑与导航",[
            .init("commandCopy","复制",8,.maskCommand),.init("commandPaste","粘贴",9,.maskCommand),
            .init("commandCut","剪切",7,.maskCommand),.init("commandSelectAll","全选",0,.maskCommand),
            .init("commandUndo","撤销",6,.maskCommand),.init("commandRedo","重做",6,[.maskCommand,.maskShift]),
            .init("commandFind","查找",3,.maskCommand),.init("commandSave","保存",1,.maskCommand),
            .init("commandDelete","删除到行首",51,.maskCommand),.init("deleteForward","向前删除",117),
            .init("pageUp","上翻页",116),.init("pageDown","下翻页",121),.init("scrollToTop","回到顶部",115),
            .init("scrollToBottom","前往底部",119),.init("lineStart","移到行首",123,.maskCommand),.init("lineEnd","移到行尾",124,.maskCommand)]),
        ("窗口与系统",[
            .init("commandTab","切换应用",48,.maskCommand),.init("commandNextWindow","切换窗口",50,.maskCommand),
            .init("commandNew","新建窗口",45,.maskCommand),.init("commandClose","关闭窗口",13,.maskCommand),
            .init("commandMinimize","最小化",46,.maskCommand),.init("commandHide","隐藏应用",4,.maskCommand),
            .init("toggleFullScreen","切换全屏",3,[.maskCommand,.maskControl]),.init("commandNewTab","新建标签页",17,.maskCommand),
            .init("commandPreviousTab","上一标签页",48,[.maskControl,.maskShift]),.init("commandNextTab","下一标签页",48,.maskControl),
            .init("missionControl","调度中心",126,.maskControl),.init("appExpose","应用窗口",125,.maskControl),
            .init("spaceLeft","左侧桌面",123,.maskControl),.init("spaceRight","右侧桌面",124,.maskControl),
            .init("spotlight","聚焦搜索",49,.maskCommand),.init("screenshot","截屏工具",23,[.maskCommand,.maskShift])]),
        ("音量与播放",[.init("volumeUp","音量 +"),.init("volumeDown","音量 −"),.init("volumeMute","静音"),
                  .init("playPause","播放 / 暂停"),.init("mediaPrevious","上一首"),.init("mediaNext","下一首")])
    ]
    static let all=Dictionary(uniqueKeysWithValues:categories.flatMap{$0.1}.map{($0.id,$0)})
    static let media:[String:Int]=["volumeUp":0,"volumeDown":1,"volumeMute":7,"playPause":16,"mediaNext":17,"mediaPrevious":18]
}
extension Shortcut {
    var display:String {
        let flags=CGEventFlags(rawValue:modifierFlagsRawValue)
        let mods:[(CGEventFlags,String)]=[(.maskControl,"⌃"),(.maskAlternate,"⌥"),(.maskShift,"⇧"),(.maskCommand,"⌘")]
        let labels:[UInt16:String]=[36:"↩",48:"⇥",49:"空格",51:"⌫",53:"Esc",123:"←",124:"→",125:"↓",126:"↑"]
        return mods.filter{flags.contains($0.0)}.map{$0.1}.joined()+(labels[keyCode] ?? keyLabel ?? "键 \(keyCode)")
    }
}
extension Binding {
    var display:String {
        if action=="customShortcut" {return shortcut?.display ?? "未设置"}
        if action=="openCustomApplication" {return "打开 "+(appName ?? "应用")}
        return ActionChoice.all[action]?.name ?? "未知动作"
    }
    var isOff:Bool { action=="disabled" }
    var arrow:UInt16? {
        if action=="customShortcut",let code=shortcut?.keyCode,(123...126).contains(code),
           (shortcut?.modifierFlagsRawValue ?? 0)==0 { return code }
        return action.hasPrefix("arrow") ? ActionChoice.all[action]?.key : nil
    }
    var repeatable:Bool {
        arrow != nil || ["volumeUp","volumeDown","deleteBackward","deleteForward","pageUp","pageDown","space","tab","lineStart","lineEnd"].contains(action)
    }
    var valid:Bool {
        if action=="customShortcut" {return shortcut != nil}
        if action=="openCustomApplication" {return !(bundleID ?? "").isEmpty}
        return ActionChoice.all[action] != nil
    }
}

enum HoldMode:String,Codable,CaseIterable {
    case none,repeatSingle,repeatLong,pressSingle,pressLong
    var trigger:ButtonTrigger { self == .repeatLong || self == .pressLong ? .longPress:.singleClick }
    var presses:Bool {self == .pressSingle || self == .pressLong}
    var title:String {
        switch self {
        case .none:return "不重复"
        case .repeatSingle:return "重复单击动作"
        case .repeatLong:return "重复长按动作"
        case .pressSingle:return "按住方向键"
        case .pressLong:return "长按后按住方向键"
        }
    }
}
extension Layout {
    func allows(_ mode:HoldMode,on key:RemoteButton)->Bool {
        if mode == .none {return true}
        if mode.trigger == .singleClick && !binding(key,.longPress).isOff {return false}
        let target=binding(key,mode.trigger)
        if mode.presses {return (key == .left || key == .right) && target.arrow != nil}
        return target.repeatable
    }
    func hold(_ key:RemoteButton)->HoldMode {
        let preferred=holds?[key.rawValue] ?? (RemoteButton.repeatDefaults.contains(key) ? .repeatSingle : .none)
        return allows(preferred,on:key) ? preferred : .none
    }
    func holdTitle(_ key:RemoteButton)->String {
        let h=hold(key)
        if h == .none {return "按住时"}
        return (h.presses ? "按住 " : "按住时 重复 ")+binding(key,h.trigger).display
    }
    mutating func setHold(_ mode:HoldMode,_ key:RemoteButton){
        if holds==nil {holds=[:]}
        let resolved=allows(mode,on:key) ? mode : HoldMode.none
        holds?[key.rawValue]=resolved
    }
    mutating func set(_ value:Binding,_ key:RemoteButton,_ trigger:ButtonTrigger) {
        guard value.valid else {return}
        let id=key.rawValue
        let old=hold(key)
        if trigger == .singleClick {
            buttonBindings[id]=value.action
            buttonShortcuts[id]=value.action=="customShortcut" ? value.shortcut : nil
            if value.action=="openCustomApplication" {
                if apps==nil {apps=[:]}
                apps?[id]=value
            } else {apps?[id]=nil}
        } else {
            secondaryButtonBindings[id,default:[:]][trigger.rawValue]=value
        }
        if !allows(old,on:key) {setHold(.none,key)}
        else if trigger == .singleClick && holds?[id] == nil && allows(.repeatSingle,on:key) {
            setHold(.repeatSingle,key)
        }
    }
    var doubleDelay:Double {min(0.5,max(0.05,doubleSeconds ?? 0.27))}
    var longDelay:Double {min(1,max(0.3,longSeconds ?? 0.55))}
}

// Immutable V1 profiles remain the recovery baseline. Each device gets its own
// versioned override. A failed or unreadable record never replaces the original.
final class MappingStore:ObservableObject {
    let defaults:UserDefaults
    private(set) var profiles:[Profile]
    @Published private(set) var layout:Layout
    @Published private(set) var activeID:String
    @Published private(set) var editingID:String
    @Published var selected:RemoteButton = .ok
    @Published var down=Set<RemoteButton>()
    @Published var speaking=false
    @Published var connected=false
    @Published var battery:Int?
    @Published var message="更改自动保存"
    @Published var error:String?
    @Published var locked=false
    @Published var undoLayout:Layout?
    var onChange: (Layout)->Void = {_ in}
    init(profiles:[Profile],defaults:UserDefaults = .standard) {
        self.profiles=profiles; self.defaults=defaults
        let remembered=defaults.string(forKey:"peripheral")
        let p=remembered.flatMap { name in profiles.first { $0.bluetoothIdentifier?.uuidString == name } } ?? profiles.first
        let id=p?.id ?? "local"
        activeID=id;editingID=id;layout=p?.mappings ?? .localDefault
        layout=load(id)
    }
    func base(_ id:String)->Layout {profiles.first{$0.id==id}?.mappings ?? .localDefault}
    func key(_ id:String)->String {"mappingV2."+id}
    func load(_ id:String)->Layout {
        guard let bytes=defaults.data(forKey:key(id)) else {return base(id)}
        if let l=try? JSONDecoder().decode(Layout.self,from:bytes) {return l}
        error="已保存的映射无法读取，原数据仍保留。"
        return base(id)
    }
    func activate(_ id:UUID?) {
        guard let id else {return}
        if !profiles.contains(where: { $0.bluetoothIdentifier == id }),
           let slot = profiles.firstIndex(where: { $0.id.hasPrefix("portable-RC003-") && $0.bluetoothIdentifier == nil }) {
            // Persist the association locally only. Never overwrite an unreadable V1 record.
            guard let prior = defaults.data(forKey:"profilesV1"),
                  let existing = try? JSONDecoder().decode([Profile].self, from: prior),
                  existing.map(\.id) == profiles.map(\.id) else {return}
            var next = profiles
            next[slot].bluetoothIdentifier = id
            guard let data = try? JSONEncoder().encode(next) else {return}
            defaults.set(data, forKey:"profilesV1")
            profiles = next
        }
        guard let p=profiles.first(where:{$0.bluetoothIdentifier==id}),p.id != activeID else {return}
        let follows=editingID==activeID
        activeID=p.id
        if follows {edit(activeID)}
        onChange(load(activeID))
    }
    func edit(_ id:String){
        guard id != editingID else {return}
        editingID=id; undoLayout=nil;error=nil;layout=load(id);message="更改自动保存"
    }
    @discardableResult func save(_ next:Layout)->Bool {
        if next==layout {return true}
        let k=key(editingID)
        let prior=defaults.data(forKey:k)
        if let prior,(try? JSONDecoder().decode(Layout.self,from:prior))==nil {
            error="此遥控器的配置无法解析，已保留原始记录。";return false
        }
        guard let data=try? JSONEncoder().encode(next) else {error="无法编码按键配置";return false}
        defaults.set(data,forKey:k)
        guard defaults.synchronize(),defaults.data(forKey:k)==data else {
            if let prior {defaults.set(prior,forKey:k)} else {defaults.removeObject(forKey:k)}
            error="保存失败，已保留原有设置。";return false
        }
        undoLayout=layout;layout=next;message="已自动保存";error=nil
        if editingID==activeID {onChange(next)}
        return true
    }
    func bind(_ b:Binding,_ button:RemoteButton,_ trigger:ButtonTrigger) {
        var next=layout; next.set(b,button,trigger);save(next)
    }
    func update(_ pressed:Set<RemoteButton>) {
        if !locked,let button=pressed.subtracting(down).first {selected=button}
        down=pressed
    }
}
