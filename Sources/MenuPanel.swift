import AppKit

extension NSWindow {
    // Give the window itself initial focus. AppKit still owns the key-view
    // loop, including Tab, Shift-Tab and text field editing.
    @MainActor func presentWithoutSelectingButton() {
        let keyboard = NSApp.currentEvent?.type == .keyDown
        makeKeyAndOrderFront(nil)
        if !keyboard { clearButtonFocus() }
    }

    @MainActor func clearButtonFocus() {
        if !(firstResponder is NSTextView) { makeFirstResponder(nil) }
    }
}

// NSPopover moves the whole window to center its arrow. Keep the panel's top
// edge fixed and cut the arrow into the material at the button's live midpoint.
@MainActor final class MenuPanel:NSPanel {
    private let material=NSVisualEffectView()
    private let tipHeight:CGFloat=10
    private weak var anchor:NSView?
    private let bodyView:NSView
    private(set) var arrowX:CGFloat=0

    init(body:NSView) {
        bodyView=body
        super.init(contentRect:.zero,styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:true)
        isReleasedWhenClosed=false
        isOpaque=false
        backgroundColor = .clear
        hasShadow=true
        hidesOnDeactivate=false
        level = .popUpMenu
        collectionBehavior=[.transient,.moveToActiveSpace,.fullScreenAuxiliary]
        animationBehavior = .none
        material.material = .popover
        material.blendingMode = .behindWindow
        material.state = .active
        contentView=material
        material.addSubview(body)
    }
    override var canBecomeKey:Bool {true}
    override func sendEvent(_ event: NSEvent) {
        if event.type == .leftMouseDown { clearButtonFocus() }
        super.sendEvent(event)
    }
    override func cancelOperation(_ sender:Any?) {close()}

    private var buttonRect:NSRect? {
        guard let anchor,let window=anchor.window else{return nil}
        return window.convertToScreen(anchor.convert(anchor.bounds,to:nil))
    }
    func show(on button:NSView,height:CGFloat){
        guard let window=button.window,let screen=window.screen ?? NSScreen.main else{return}
        anchor=button
        guard let rect=buttonRect else{return}
        let visible=screen.visibleFrame.insetBy(dx:6,dy:0)
        let centerX=window.frame.height>0 ? rect.midX : visible.maxX-Panel.width/2
        let x=max(visible.minX,min(visible.maxX-Panel.width,centerX-Panel.width/2))
        let top=window.frame.height>0 ? min(rect.minY,visible.maxY) : visible.maxY
        layout(at:NSPoint(x:x.rounded(),y:top),height:height)
        let center=NotificationCenter.default
        button.postsFrameChangedNotifications=true
        center.addObserver(self,selector:#selector(updateArrow),name:NSView.frameDidChangeNotification,object:button)
        center.addObserver(self,selector:#selector(updateArrow),name:NSWindow.didMoveNotification,object:window)
        center.addObserver(self,selector:#selector(updateArrow),name:NSWindow.didResizeNotification,object:window)
        presentWithoutSelectingButton()
    }
    func resizeContent(height:CGFloat){
        guard isVisible else{return}
        layout(at:NSPoint(x:frame.minX,y:frame.maxY),height:height)
    }
    private func layout(at topLeft:NSPoint,height measuredHeight:CGFloat){
        let height=ceil(measuredHeight)
        let size=NSSize(width:Panel.width,height:height+tipHeight)
        let target=NSRect(x:topLeft.x,y:topLeft.y-size.height,width:size.width,height:size.height)
        if frame != target {setFrame(target,display:false)}
        bodyView.frame=NSRect(x:0,y:0,width:size.width,height:height)
        updateArrow()
    }
    @objc private func updateArrow(){
        guard let rect=buttonRect else{return}
        let size=material.bounds.size
        let x=(anchor?.window?.frame.height ?? 0)>0 ? min(max(rect.midX-frame.minX,28),size.width-28) : size.width/2
        guard x != arrowX || material.maskImage?.size != size else{return}
        arrowX=x
        let y=size.height-tipHeight
        material.maskImage=NSImage(size:size,flipped:false){ _ in
            NSColor.black.setFill()
            NSBezierPath(roundedRect:NSRect(x:0,y:0,width:size.width,height:y),xRadius:16,yRadius:16).fill()
            let tip=NSBezierPath()
            tip.move(to:NSPoint(x:x-12,y:y))
            tip.curve(to:NSPoint(x:x-2,y:y+9),controlPoint1:NSPoint(x:x-8,y:y),controlPoint2:NSPoint(x:x-4,y:y+7))
            tip.curve(to:NSPoint(x:x+2,y:y+9),controlPoint1:NSPoint(x:x-1,y:y+10.3),controlPoint2:NSPoint(x:x+1,y:y+10.3))
            tip.curve(to:NSPoint(x:x+12,y:y),controlPoint1:NSPoint(x:x+4,y:y+7),controlPoint2:NSPoint(x:x+8,y:y))
            tip.close()
            tip.fill()
            return true
        }
        invalidateShadow()
    }
    override func resignKey(){
        super.resignKey()
        // A click on the status item belongs to its toggle action. Closing here
        // as well would let the same click open a second session.
        if isVisible, buttonRect?.contains(NSEvent.mouseLocation) != true {close()}
    }
    override func close(){
        guard anchor != nil else{return}
        let center=NotificationCenter.default
        center.removeObserver(self,name:NSView.frameDidChangeNotification,object:anchor)
        center.removeObserver(self,name:NSWindow.didMoveNotification,object:anchor?.window)
        center.removeObserver(self,name:NSWindow.didResizeNotification,object:anchor?.window)
        anchor=nil
        super.close()
    }
}
