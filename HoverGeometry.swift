import Foundation

func quotaFrame(anchor: NSRect, capsuleSize: NSSize, panelSize: NSSize, area: NSRect) -> (frame: NSRect, capsuleFrame: NSRect, anchorRight: Bool) {
    let anchorRight = anchor.midX >= area.midX
    var frame = NSRect(x: anchorRight ? anchor.maxX - panelSize.width : anchor.minX,
                       y: anchor.maxY - panelSize.height,
                       width: panelSize.width, height: panelSize.height)
    frame.origin.x = min(max(frame.minX, area.minX), area.maxX - panelSize.width)
    frame.origin.y = min(max(frame.minY, area.minY), area.maxY - panelSize.height)
    let capsuleOrigin = NSPoint(x: anchorRight ? frame.maxX - capsuleSize.width : frame.minX,
                                y: frame.maxY - capsuleSize.height)
    return (frame, NSRect(origin: capsuleOrigin, size: capsuleSize), anchorRight)
}
