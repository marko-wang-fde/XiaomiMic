import Foundation

// Receives only physical RC003 button transitions, always on the main run loop.
final class GestureEngine {
    private(set) var layout:Layout
    private var recognizer=RemoteButtonGestureRecognizer()
    private var pending=[RemoteButton:Timer]()
    private var longTimers=[RemoteButton:Timer]()
    private var repeats=[RemoteButton:Timer]()
    private var held=Set<RemoteButton>()
    private var repeating=Set<RemoteButton>()
    private var latched=[RemoteButton:UInt16]()
    private var second=Set<RemoteButton>()
    var fire:(RemoteButton,Binding)->Void = { _,_ in }
    var arrow:(UInt16,Bool)->Void = {_,_ in}
    init(_ layout:Layout){ self.layout=layout }
    func replace(_ new:Layout) { reset();layout=new }
    func press(_ key:RemoteButton){
        guard held.insert(key).inserted else {return}
        let double = !layout.binding(key,.doubleClick).isOff
        let long = !layout.binding(key,.longPress).isOff
        if double || long {
            let isSecond = pending[key] != nil
            if isSecond {second.insert(key)}
            apply(recognizer.press(key,recognizesDoubleClick:double,recognizesLongPress:long))
            if double && !long && !isSecond && layout.hold(key) != .none {
                scheduleRepeat(key,layout.doubleDelay)
            }
        } else {
            execute(key,.singleClick)
        }
    }
    func release(_ key:RemoteButton) {
        guard held.remove(key) != nil else {return}
        repeats.removeValue(forKey:key)?.invalidate()
        if let code=latched.removeValue(forKey:key){arrow(code,false)}
        second.remove(key)
        if repeating.remove(key) != nil {
            // A double-click-capable key crossed the hold threshold.
            // Consume its pending click rather than executing it on release.
            _=recognizer.release(key)
            _=recognizer.doubleClickTimedOut(key)
            return
        }
        if recognizer.isTracking(key) {apply(recognizer.release(key))}
    }
    private func execute(_ key:RemoteButton,_ t:ButtonTrigger) {
        let b=layout.binding(key,t)
        guard !b.isOff else {return}
        let h=layout.hold(key)
        guard h != .none,h.trigger==t,held.contains(key) else {fire(key,b);return}
        if h.presses,let code=b.arrow {
            latched[key]=code;arrow(code,true)
        } else {
            fire(key,b)
            scheduleRepeat(key,t == .longPress ? interval(key):0.42)
        }
    }
    private func interval(_ key:RemoteButton)->Double {
        key == .volumeUp || key == .volumeDown ? 0.105 : 0.078
    }
    private func scheduleRepeat(_ key:RemoteButton,_ delay:Double) {
        repeats[key]?.invalidate()
        repeats[key]=later(delay){[weak self] in
            guard let self,self.held.contains(key) else {return}
            let h=self.layout.hold(key)
            guard h != .none else {return}
            self.repeating.insert(key)
            let b=self.layout.binding(key,h.trigger)
            if h.presses,let code=b.arrow {
                self.latched[key]=code; self.arrow(code,true)
            } else {
                self.fire(key,b)
                self.scheduleRepeat(key,self.interval(key))
            }
        }
    }
    private func apply(_ list:[RemoteButtonGestureRecognizer.Command]){
        for c in list {
            switch c {
            case let .trigger(k,t):execute(k,t)
            case let .cancelDoubleClickTimeout(k):pending.removeValue(forKey:k)?.invalidate()
            case let .cancelLongPressTimeout(k):longTimers.removeValue(forKey:k)?.invalidate()
            case let .scheduleDoubleClickTimeout(k):
                pending[k]?.invalidate()
                pending[k]=later(layout.doubleDelay){[weak self] in
                    guard let self else {return}
                    self.pending.removeValue(forKey:k)
                    self.apply(self.recognizer.doubleClickTimedOut(k))
                }
            case let .scheduleLongPressTimeout(k):
                longTimers[k]?.invalidate()
                longTimers[k]=later(layout.longDelay){[weak self] in
                    guard let self else {return}
                    self.longTimers.removeValue(forKey:k)
                    self.apply(self.recognizer.longPressTimedOut(k))
                }
            }
        }
    }
    func reset(){
        for group in [pending,longTimers,repeats] {group.values.forEach{$0.invalidate()}}
        pending.removeAll();longTimers.removeAll();repeats.removeAll()
        for code in latched.values {arrow(code,false)}
        latched.removeAll();repeating.removeAll();held.removeAll();second.removeAll();recognizer.reset()
    }
}
