// Only used in response to a physical TV press while Codex is the active app.
// Never query AXValue, selected text, document contents, clipboard or chat messages.
import AppKit

struct ComposerCandidate {
    let role: String
    let metadata: String
    let frame: CGRect?
    let enabled: Bool
    let editable: Bool
    func score(in window: CGRect?) -> Int? {
        guard enabled else { return nil }
        let label = metadata.lowercased()
        let blocked = ["securetextfield","password","secret","search","find","filter","rename",
            "terminal","xterm","monaco","console","address bar","api key","command palette",
            "搜索","查找","筛选","终端","重命名","密钥","密码","命令面板","地址栏"]
        if blocked.contains(where: label.contains) { return nil }
        let strong = ["prosemirror","composer","prompt-editor","prompt-textarea","chat-input",
            "message-input","message input","输入消息","消息输入","后续更改","后续修改",
            "询问任何","ask anything","follow-up"].contains(where: label.contains)
        let multiline = role == "AXTextArea"
        let text = multiline || role == "AXTextField"
        guard text || (role == "AXGroup" && strong && editable) else { return nil }
        var score = (strong ? 200 : 0) + (multiline ? 40 : 0) + (editable ? 15 : 0)
        guard let frame else {return strong ? score : nil}
        guard frame.width>=60, frame.height>=8 else {return nil}
        if let window,window.width>0,window.height>0 {
            guard window.intersects(frame) else { return nil }
            let dy = (frame.midY-window.minY)/window.height
            guard strong || (dy>=0.43 && frame.width>=140 && frame.midX>window.minX+0.18*window.width) else {return nil}
            if dy>=0.68 {score+=40}
            if frame.width>window.width*0.38 { score+=22 }
        }
        if frame.width>=260 {score+=25}
        if !strong && !multiline && !editable && frame.width<240 {return nil}
        return score
    }
}

final class CodexFocus {
    static let shared = CodexFocus()
    private let worker=DispatchQueue(label:"local.xiaomimic.composer",qos:.userInitiated)
    private let lock=NSLock()
    private var generation=0
    private(set) var result="未触发"
    private(set) var count=0
    var changed:()->Void = {}
    static func handles(_ key:RemoteButton,action:String,bundle:String?) -> Bool {
        key == .tv && action == "focusInput" && bundle == KeySender.codex
    }
    func cancel() {
        lock.lock(); generation+=1; lock.unlock()
    }
    func start(_ application:NSRunningApplication) {
        guard application.bundleIdentifier == KeySender.codex, AXIsProcessTrusted() else {return}
        lock.lock(); generation+=1; let request=generation; lock.unlock()
        count+=1; result="查找输入框"; changed()
        let pid=application.processIdentifier
        worker.async { [self] in
            let check = { [self] in
                lock.lock(); let current = generation == request; lock.unlock()
                return current && NSWorkspace.shared.frontmostApplication?.processIdentifier == pid
            }
            let report = FocusRequest(pid:pid,active:check).perform()
            DispatchQueue.main.async { [self] in
                guard generation==request else {return}
                result=report;changed()
            }
        }
    }
}

private final class FocusRequest {
    let app:AXUIElement
    let active:()->Bool
    init(pid:pid_t, active:@escaping ()->Bool) {
        app=AXUIElementCreateApplication(pid)
        self.active=active
        AXUIElementSetMessagingTimeout(app,0.18)
    }
    private func read(_ e:AXUIElement,_ key:String)->CFTypeRef? {
        var value:CFTypeRef?
        return AXUIElementCopyAttributeValue(e,key as CFString,&value) == .success ? value : nil
    }
    private func element(_ e:AXUIElement,_ key:String)->AXUIElement? {
        guard let v=read(e,key),CFGetTypeID(v)==AXUIElementGetTypeID() else {return nil}
        return (v as! AXUIElement)
    }
    private func frame(_ e:AXUIElement)->CGRect? {
        guard let p=read(e,kAXPositionAttribute),let s=read(e,kAXSizeAttribute),
              CFGetTypeID(p)==AXValueGetTypeID(),CFGetTypeID(s)==AXValueGetTypeID() else {return nil}
        var origin=CGPoint.zero,size=CGSize.zero
        guard AXValueGetValue(p as! AXValue,.cgPoint,&origin),
              AXValueGetValue(s as! AXValue,.cgSize,&size) else {return nil}
        return CGRect(origin:origin,size:size)
    }
    private func window()->AXUIElement? {
        element(app,kAXFocusedWindowAttribute) ?? element(app,kAXMainWindowAttribute)
    }
    private func current(_ w:AXUIElement)->Bool {
        guard active(),let now=window() else {return false}
        return CFEqual(now,w)
    }
    private func verified(_ e:AXUIElement)->Bool {
        if let actual=element(app,kAXFocusedUIElementAttribute),CFEqual(e,actual) {return true}
        return read(e,kAXFocusedAttribute) as? Bool == true
    }
    private func score(_ e:AXUIElement,_ role:String,_ win:CGRect?)->Int? {
        let classes=(read(e,"AXDOMClassList") as? [String] ?? []).joined(separator:" ")
        let meta=[kAXSubroleAttribute,kAXIdentifierAttribute,"AXDOMIdentifier",kAXPlaceholderValueAttribute,
                  kAXDescriptionAttribute].compactMap{read(e,$0) as? String}.joined(separator:" ")+" "+classes
        let editable=read(e,"AXEditable") as? Bool == true ||
            (read(e,"AXDOMClassList") as? [String] ?? []).contains("ProseMirror")
        return ComposerCandidate(role:role,metadata:meta,frame:frame(e),
            enabled:read(e,kAXEnabledAttribute) as? Bool != false,editable:editable).score(in:win)
    }
    private func find(in w:AXUIElement,deadline:Double)->AXUIElement? {
        let rect=frame(w)
        var best:AXUIElement?
        var highest = -1
        func consider(_ e:AXUIElement,_ role:String) {
            guard role=="AXTextArea" || role=="AXTextField" || role=="AXGroup" else {return}
            if let weight=score(e,role,rect),weight>highest {best=e;highest=weight}
        }
        // Hit testing is read-only. It locates the actual editor even with a long
        // transcript or a side panel. No mouse event or fixed-coordinate click.
        if let rect {
            for dy in [96.0,70,125,155,200,52] where dy<rect.height {
                for x in [0.55,0.38,0.68,0.26] {
                    guard uptime<deadline && active() else {return best}
                    var node:AXUIElement?
                    guard AXUIElementCopyElementAtPosition(app,Float(rect.minX+rect.width*x),
                        Float(rect.maxY-dy),&node) == .success else {continue}
                    for _ in 0..<6 {
                        guard let e=node,!CFEqual(e,w) else {break}
                        let role=read(e,kAXRoleAttribute) as? String ?? ""
                        if role=="AXTextArea" || role=="AXTextField" {
                            consider(e,role)
                            if highest>=120 {return best}
                            break
                        }
                        if role=="AXGroup",read(e,"AXEditable") as? Bool == true {consider(e,role)}
                        if role=="AXWindow" || role=="AXWebArea" {break}
                        node=element(e,kAXParentAttribute)
                    }
                }
            }
        }
        // Search from the end of the document first. Skip static content.
        var stack=[w], seen=Set<AXUIElement>()
        while let node=stack.popLast(),seen.count<4500,uptime<deadline {
            guard seen.insert(node).inserted else {continue}
            if seen.count%32==0 && !active() {return nil}
            let role=read(node,kAXRoleAttribute) as? String ?? ""
            switch role {
            case "AXTextArea","AXTextField":
                consider(node,role)
                if highest>=200 {return best}
                continue
            case "AXStaticText","AXImage","AXButton","AXToolbar","AXMenu","AXLink","AXCheckBox","AXRadioButton":continue
            case "AXGroup":
                if let classes=read(node,"AXDOMClassList") as? [String],classes.contains("ProseMirror") {
                    consider(node,role)
                }
            default:break
            }
            var children=read(node,kAXChildrenAttribute) as? [AXUIElement] ?? []
            if children.isEmpty {children=read(node,kAXVisibleChildrenAttribute) as? [AXUIElement] ?? []}
            if children.isEmpty {children=read(node,"AXContents") as? [AXUIElement] ?? []}
            stack.append(contentsOf:children.suffix(4500))
        }
        return best
    }
    private func focus(_ e:AXUIElement,in w:AXUIElement)->Bool {
        guard current(w) else {return false}
        if verified(e) {return true}
        _=AXUIElementSetAttributeValue(e,kAXFocusedAttribute as CFString,kCFBooleanTrue)
        if !verified(e),current(w) {
            _=AXUIElementSetAttributeValue(app,kAXFocusedUIElementAttribute as CFString,e)
        }
        Thread.sleep(forTimeInterval:0.035)
        guard current(w) else {return false}
        if verified(e) {return true}
        guard let role=read(e,kAXRoleAttribute) as? String,role=="AXTextArea" || role=="AXTextField" else {return false}
        _=AXUIElementPerformAction(e,kAXPressAction as CFString)
        Thread.sleep(forTimeInterval:0.045)
        return current(w) && verified(e)
    }
    func perform()->String {
        guard active() else {return "已取消"}
        let status=AXUIElementSetAttributeValue(app,"AXManualAccessibility" as CFString,kCFBooleanTrue)
        if status == .attributeUnsupported {
            _=AXUIElementSetAttributeValue(app,"AXEnhancedUserInterface" as CFString,kCFBooleanTrue)
        }
        let deadline=uptime+3.0
        var initial:AXUIElement?
        var found=false
        for attempt in 0..<12 {
            if attempt>0 {Thread.sleep(forTimeInterval:0.16)}
            guard active() else {return "已切换应用"}
            if uptime>=deadline {break}
            guard let w=window() else {continue}
            if let initial,!CFEqual(initial,w) {return "已切换窗口"}
            initial=w
            if let e=find(in:w,deadline:min(deadline,uptime+0.68)) {
                found=true
                if focus(e,in:w) {return "已聚焦"}
            }
        }
        if initial==nil {return "没有前台窗口"}
        return found ? "焦点未确认":"未找到输入框"
    }
}
