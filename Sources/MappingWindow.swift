import AppKit
import SwiftUI
import UniformTypeIdentifiers

final class MappingWindow:NSObject,NSWindowDelegate {
    private var window:NSWindow?
    var preview:Bool {window?.isVisible == true && NSApp.isActive}
    let model:MappingStore
    let resetGestures:()->Void
    init(_ model:MappingStore,reset:@escaping ()->Void) {self.model=model;resetGestures=reset}
    func show(){
        if window==nil {
            let view=MappingHome(model:model)
            let w=NSWindow(contentRect:NSRect(x:0,y:0,width:920,height:714),
                           styleMask:[.titled,.closable,.miniaturizable,.resizable],backing:.buffered,defer:false)
            w.title="小米麦 · 按键映射"
            w.contentView=NSHostingView(rootView:view)
            w.setContentSize(NSSize(width:920,height:714))
            w.contentMinSize=NSSize(width:858,height:500)
            w.contentMaxSize=NSSize(width:1100,height:750)
            w.isReleasedWhenClosed=false; w.delegate=self
            w.center()
            w.setFrameAutosaveName("XiaomiMicMappingWindow")
            window=w
        }
        resetGestures()
        NSApp.activate(ignoringOtherApps:true)
        window?.makeKeyAndOrderFront(nil)
    }
    func windowDidBecomeKey(_ notification:Notification){resetGestures()}
    func windowWillClose(_ notification:Notification){
        resetGestures();model.down=[];model.locked=false;window=nil
    }
}

struct EditorTarget:Identifiable {
    let id=UUID()
    let key:RemoteButton
    let trigger:ButtonTrigger
    let hold:Bool
}
struct MappingHome:View {
    @ObservedObject var model:MappingStore
    @State var target:EditorTarget?
    @State var timing=false
    @State var restore=false
    private var deviceTitle:String {
        let index=model.profiles.firstIndex{$0.id==model.editingID} ?? 0
        return "小米蓝牙遥控器 2 Pro"+(model.profiles.count>1 ? " · \(index+1)" : "")
    }
    var body:some View {
        VStack(spacing:0){
            HStack(spacing:15){
                VStack(alignment:.leading,spacing:4){
                    Text("按键映射").font(.system(size:22,weight:.bold))
                    Text("点击遥控器按键或动作格进行设置").font(.system(size:12)).foregroundStyle(.secondary)
                }
                Spacer()
                HStack(spacing:7){
                    Circle().fill(model.connected && model.activeID==model.editingID ? Color.green:Color.secondary).frame(width:7,height:7)
                    Menu {
                        ForEach(Array(model.profiles.enumerated()),id:\.element.id){i,p in
                            Button {model.edit(p.id)} label:{
                                Label("小米蓝牙遥控器 2 Pro · \(i+1)"+(model.activeID==p.id && model.connected ? "（已连接）":""),
                                      systemImage:model.editingID==p.id ? "checkmark":"dot.radiowaves.left.and.right")
                            }
                        }
                    } label:{ Text(deviceTitle).fontWeight(.medium) }
                    .menuStyle(.borderlessButton).fixedSize().disabled(model.profiles.count<2)
                    if model.activeID==model.editingID,model.connected,let battery=model.battery {
                        Image(systemName:battery>60 ? "battery.75percent":"battery.25percent")
                        Text("\(battery)%").monospacedDigit().fixedSize()
                    }
                }
                .font(.system(size:13))
                .fixedSize(horizontal:true,vertical:false).padding(.vertical,8).padding(.horizontal,11)
                .background(Color.accentColor.opacity(0.08),in:RoundedRectangle(cornerRadius:9))
                Button{timing=true} label:{Label("手势时间",systemImage:"timer")}
                .controlSize(.large)
            }.padding(.horizontal,24).padding(.vertical,13)
            Divider()
            ScrollView(.vertical){
                RemoteMappingCanvas(model:model,onEdit:{ key,t in
                    target=EditorTarget(key:key,trigger:t,hold:false)
                },onEditHold:{key in target=EditorTarget(key:key,trigger:.singleClick,hold:true)})
                .padding(.horizontal,24).padding(.vertical,9)
            }.scrollBounceBehavior(.basedOnSize)
            Divider()
            HStack(spacing:14){
                Toggle("锁定当前按键",isOn:$model.locked).toggleStyle(.switch).controlSize(.small)
                    .help("按实体键时只高亮，不切换当前选中项")
                Text(model.editingID==model.activeID ? (model.connected ? "按遥控器可定位按键" : "未连接，仍可编辑") : "正在编辑另一支遥控器")
                    .foregroundStyle(.secondary).font(.caption)
                Spacer()
                if let error=model.error {Text(error).foregroundStyle(.red).font(.caption)}
                else {Label(model.message,systemImage:"checkmark.circle").font(.caption).foregroundStyle(.secondary)}
                Button("撤销"){
                    if let old=model.undoLayout,model.save(old){model.undoLayout=nil}
                }.disabled(model.undoLayout==nil).keyboardShortcut("z",modifiers:.command)
                Button("恢复初始映射…"){restore=true}
                    .disabled(model.layout==model.base(model.editingID))
            }.padding(.horizontal,24).padding(.vertical,10)
        }
        .background(Color(nsColor:.windowBackgroundColor))
        .sheet(item:$target){item in BindingEditor(model:model,key:item.key,trigger:item.trigger,hold:item.hold)}
        .sheet(isPresented:$timing){TimingEditor(model:model)}
        .alert("恢复这支遥控器的初始映射？",isPresented:$restore){
            Button("取消",role:.cancel){}
            Button("恢复",role:.destructive){model.save(model.base(model.editingID))}
        } message:{Text("将恢复首次导入的按键和手势设置。不会改动原版无线麦。")}
    }
}

final class Recorder:ObservableObject {
    @Published var recording=false
    private var token:Any?
    func begin(_ save:@escaping (Shortcut)->Void) {
        stop(); recording=true
        // An accessibility press can precede the sheet becoming the key window.
        // Accept only local events delivered to the active editor sheet.
        token=NSEvent.addLocalMonitorForEvents(matching:.keyDown){[weak self] e in
            guard let self, self.recording, NSApp.isActive, let sheet=NSApp.keyWindow,
                  sheet.isSheet, e.window === sheet else {return e}
            if e.isARepeat {return nil}
            let flags=e.modifierFlags.intersection([.shift,.control,.option,.command])
            self.stop()
            if e.keyCode==53 && flags.isEmpty {return nil}
            let special:[UInt16:String]=[115:"Home",116:"PgUp",117:"⌦",119:"End",121:"PgDn",122:"F1",120:"F2",99:"F3",118:"F4",96:"F5",97:"F6",98:"F7",100:"F8",101:"F9",109:"F10",103:"F11",111:"F12",76:"⌤"]
            let label=special[e.keyCode] ?? e.charactersIgnoringModifiers?.uppercased() ?? "键 \(e.keyCode)"
            save(Shortcut(keyCode:e.keyCode,modifierFlagsRawValue:UInt64(flags.rawValue),keyLabel:label))
            return nil
        }
    }
    func stop(){
        if let token {NSEvent.removeMonitor(token)}
        token=nil;recording=false
    }
    deinit{if let token {NSEvent.removeMonitor(token)}}
}

struct BindingEditor:View {
    @ObservedObject var model:MappingStore
    let key:RemoteButton
    @State var trigger:ButtonTrigger
    @State var hold:Bool
    @State private var category=0
    @State private var selectionError=""
    @StateObject private var recorder=Recorder()
    @Environment(\.dismiss) private var dismiss
    init(model:MappingStore,key:RemoteButton,trigger:ButtonTrigger,hold:Bool) {
        self.model=model;self.key=key
        _trigger=State(initialValue:trigger);_hold=State(initialValue:hold)
        _category=State(initialValue:ActionChoice.categories.firstIndex(where:{$0.1.contains(where:{$0.id==model.layout.binding(key,trigger).action})}) ?? 0)
    }
    var value:Binding {model.layout.binding(key,trigger)}
    func choose(_ b:Binding) {
        recorder.stop();selectionError=""
        model.bind(b,key,trigger)
    }
    private func pickApplication(){
        recorder.stop()
        let p=NSOpenPanel();p.allowedContentTypes=[.applicationBundle];p.allowsMultipleSelection=false
        p.canChooseFiles=true;p.canChooseDirectories=false;p.treatsFilePackagesAsDirectories=false
        p.directoryURL=URL(fileURLWithPath:"/Applications")
        p.prompt="设为按键动作"
        guard p.runModal() == .OK,let url=p.url else {return}
        guard let id=Bundle(url:url)?.bundleIdentifier,id != Bundle.main.bundleIdentifier else {
            selectionError="请选择一个其他的 macOS 应用。";return
        }
        choose(Binding(action:"openCustomApplication",bundleID:id,appName:url.deletingPathExtension().lastPathComponent))
    }
    private func chip(_ label:String,selected:Bool,action:@escaping ()->Void)->some View {
        Button(action:action){
            Text(label).font(.system(size:13,weight:selected ? .semibold:.regular))
                .foregroundStyle(selected ? Color.white:Color.primary)
                .frame(maxWidth:.infinity,minHeight:32)
                .background(selected ? Color.accentColor : Color.primary.opacity(0.055),in:RoundedRectangle(cornerRadius:7))
                .contentShape(Rectangle())
        }.buttonStyle(.plain)
    }
    var body:some View {
        VStack(alignment:.leading,spacing:15){
            HStack {
                Label(key.name,systemImage:key.systemImage).font(.title2.bold())
                Spacer()
                Button("完成"){recorder.stop();dismiss()}.keyboardShortcut(.defaultAction).buttonStyle(.borderedProminent)
            }
            Picker("触发方式",selection:SwiftUI.Binding<Int>(
                get:{hold ? 3 : ButtonTrigger.allCases.firstIndex(of:trigger) ?? 0},
                set:{index in
                    recorder.stop();hold=index==3;selectionError=""
                    if !hold {trigger=ButtonTrigger.allCases[index];category=ActionChoice.categories.firstIndex{$0.1.contains{$0.id==value.action}} ?? 0}
                })){
                Text("单击").tag(0);Text("双击").tag(1);Text("长按").tag(2);Text("按住时").tag(3)
            }.labelsHidden().pickerStyle(.segmented)
            if hold {holdView} else {actions}
            Spacer(minLength:0)
            Divider()
            HStack{
                if let error=model.error {Text(error).foregroundStyle(.red)}
                else if !selectionError.isEmpty {Text(selectionError).foregroundStyle(.red)}
                else {
                    Label(recorder.recording ? "请按下快捷键，Esc 取消录制" : model.message,systemImage:recorder.recording ? "keyboard":"checkmark.circle")
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if !hold {
                    Button("清除动作"){choose(Binding(action:"disabled"))}.disabled(value.isOff)
                } else {
                    Button("清除按住设置"){setHold(.none)}.disabled(model.layout.hold(key) == .none)
                }
            }.font(.callout)
        }
        .padding(22).frame(width:606,height:465)
        .onDisappear{recorder.stop()}
        .onChange(of:model.editingID){_,_ in recorder.stop();dismiss()}
        .onReceive(NotificationCenter.default.publisher(for:NSApplication.didResignActiveNotification)){_ in recorder.stop()}
    }
    @ViewBuilder private var actions:some View {
        HStack {
            Text("当前动作").foregroundStyle(.secondary)
            Text(value.display).fontWeight(.semibold).foregroundStyle(Color.accentColor).lineLimit(1)
            Spacer()
            Button{ if recorder.recording {recorder.stop()} else {recorder.begin{ choose(Binding(action:"customShortcut",shortcut:$0)) }} }label:{
                Label(recorder.recording ? "取消录制":"录制快捷键",systemImage:"keyboard")
            }
            Button(action:pickApplication){Label("打开应用…",systemImage:"app")}
        }
        HStack(spacing:0) {
            VStack(alignment:.leading,spacing:5){
                ForEach(ActionChoice.categories.indices,id:\.self){i in
                    Button {recorder.stop();category=i} label:{
                        HStack {
                            Image(systemName:["star","text.cursor","macwindow","speaker.wave.2"][i]).frame(width:16)
                            Text(ActionChoice.categories[i].0)
                            Spacer()
                        }.padding(8).background(category==i ? Color.accentColor.opacity(0.13):.clear,in:RoundedRectangle(cornerRadius:7))
                            .foregroundStyle(category==i ? Color.accentColor:Color.primary)
                            .contentShape(Rectangle())
                    }.buttonStyle(.plain)
                }
                Spacer()
            }.frame(width:132).padding(.trailing,12)
            Divider()
            LazyVGrid(columns:Array(repeating:GridItem(.flexible(),spacing:8),count:3),spacing:8) {
                ForEach(ActionChoice.categories[category].1){item in
                    chip(item.name,selected:value.action==item.id){choose(Binding(action:item.id))}
                }
            }.padding(.leading,13).frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.top)
        }.frame(height:235)
        Text(trigger == .doubleClick ? "设置双击后，第一次松开会短暂等待第二次按键。" :
             trigger == .longPress ? "达到长按时间后触发一次。需要连续执行时，请在「按住时」中设置。" :
             "在设置窗口之外按下遥控器，即可测试当前动作。")
            .font(.caption).foregroundStyle(.secondary)
    }
    private func setHold(_ mode:HoldMode) {
        var next=model.layout;next.setHold(mode,key);model.save(next)
    }
    @ViewBuilder private var holdView:some View {
        Text("选择按住按键时的行为").font(.headline)
        LazyVGrid(columns:[GridItem(.flexible()),GridItem(.flexible())],spacing:10) {
            ForEach(HoldMode.allCases.filter{$0 != .none && (!$0.presses || key == .left || key == .right)},id:\.self){mode in
                let allowed=model.layout.allows(mode,on:key)
                let selected=model.layout.hold(key)==mode
                Button{setHold(mode)}label:{
                    VStack(alignment:.leading,spacing:8){
                        Label(mode.title,systemImage:selected ? "checkmark.circle.fill":"circle").fontWeight(.semibold)
                        Text(holdExplanation(mode,allowed)).font(.callout).lineLimit(3).foregroundStyle(.secondary)
                    }.padding(12).frame(maxWidth:.infinity,minHeight:90,alignment:.topLeading)
                        .background(selected ? Color.accentColor.opacity(0.12):Color.primary.opacity(0.045),in:RoundedRectangle(cornerRadius:9))
                        .contentShape(Rectangle())
                }.buttonStyle(.plain).disabled(!allowed).opacity(allowed ? 1:0.88)
            }
        }
        Text("清除按住设置后，单击、双击和长按仍然有效。").font(.caption).foregroundStyle(.secondary)
    }
    private func holdExplanation(_ mode:HoldMode,_ allowed:Bool)->String {
        let b=model.layout.binding(key,mode.trigger)
        if mode.trigger == .singleClick && !model.layout.binding(key,.longPress).isOff {return "需先清除长按动作「"+model.layout.binding(key,.longPress).display+"」。"}
        if b.isOff {return "请先设置"+mode.trigger.name+"动作。"}
        if !allowed {return mode.presses ? "请将"+mode.trigger.name+"设置为方向键。" : "「"+b.display+"」不支持重复。"}
        return (mode.presses ? "持续按住":"连续执行")+"「"+b.display+"」，松手停止。"
    }
}

struct TimingEditor:View {
    @ObservedObject var model:MappingStore
    @Environment(\.dismiss) private var dismiss
    private func row(_ name:String,_ interval:ClosedRange<Double>,_ key:WritableKeyPath<Layout,Double?>,_ initial:Double)->some View {
        HStack{
            Text(name).frame(width:95,alignment:.leading)
            Slider(value:SwiftUI.Binding(get:{model.layout[keyPath:key] ?? initial},set:{v in
                var next=model.layout; next[keyPath:key]=v;model.save(next)
            }),in:interval,step:0.01)
            Text("\(Int(((model.layout[keyPath:key] ?? initial)*1000).rounded())) ms").monospacedDigit().frame(width:70,alignment:.trailing)
        }
    }
    var body:some View {
        VStack(alignment:.leading,spacing:16){
            Text("手势时间").font(.title2.bold())
            Text("仅影响这支遥控器的普通按键，语音键仍然按下即说。").foregroundStyle(.secondary)
            row("双击等待时间",0.05...0.5,\.doubleSeconds,0.27)
            row("长按判定时间",0.3...1,\.longSeconds,0.55)
            HStack {
                Button("恢复默认时间"){var next=model.layout;next.doubleSeconds=nil;next.longSeconds=nil;model.save(next)}
                Spacer()
                Button("完成"){dismiss()}.keyboardShortcut(.defaultAction)
            }
        }.padding(24).frame(width:480)
    }
}
