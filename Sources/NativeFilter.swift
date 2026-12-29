import AppKit

// If macOS refuses exclusive device access, the RC003's TV key may also
// produce ISO Section or Grave. Only gate exact events armed by raw reports.
final class NativeFilter {
    static let marker:Int64=0x584d49435631
    private var tap:CFMachPort?
    private var source:CFRunLoopSource?
    private var until=[Int64:TimeInterval]()
    private static let code:[UInt16:Int64]=[0x35:10,0x28:36,0x4a:115,0x4f:124,0x50:123,0x51:125,
        0x52:126,0x65:110,0x66:90,0x3e:96]
    func arm(_ edges:Set<UInt16>){
        guard tap != nil else {return}
        let deadline=uptime+0.18
        for usage in edges {
            if let code=Self.code[usage] {until[code]=deadline}
            if usage==0x35 {until[50]=deadline}
        }
    }
    func start()->Bool {
        if tap != nil {return true}
        let mask:CGEventMask=(1 << CGEventType.keyDown.rawValue) | (1 << CGEventType.keyUp.rawValue)
        guard let port=CGEvent.tapCreate(tap:.cgSessionEventTap,place:.headInsertEventTap,
            options:.defaultTap,eventsOfInterest:mask,callback:{ _,type,event,context in
                let pass=Unmanaged.passUnretained(event)
                guard let context else {return pass}
                let filter=Unmanaged<NativeFilter>.fromOpaque(context).takeUnretainedValue()
                if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                    if let tap=filter.tap {CGEvent.tapEnable(tap:tap,enable:true)}
                    return pass
                }
                guard event.getIntegerValueField(.eventSourceUserData) != NativeFilter.marker,
                      let deadline=filter.until[event.getIntegerValueField(.keyboardEventKeycode)],uptime<deadline
                else {return pass}
                return nil
            },userInfo:Unmanaged.passUnretained(self).toOpaque()) else {return false}
        tap=port
        source=CFMachPortCreateRunLoopSource(nil,port,0)
        CFRunLoopAddSource(CFRunLoopGetMain(),source,.commonModes)
        CGEvent.tapEnable(tap:port,enable:true)
        return true
    }
    func stop(){
        if let source {CFRunLoopRemoveSource(CFRunLoopGetMain(),source,.commonModes)}
        if let tap {CFMachPortInvalidate(tap)}
        source=nil;tap=nil;until.removeAll()
    }
}
