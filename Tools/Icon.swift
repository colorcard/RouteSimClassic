import AppKit
let folder = URL(fileURLWithPath: CommandLine.arguments[1])
let icon = NSImage(contentsOfFile:"Resources/Images/app.png")!
for n in [16,32,128,256,512] {
    for scale in [1,2] {
        let count=n*scale
        let rep=NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:count,pixelsHigh:count,bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current=NSGraphicsContext(bitmapImageRep:rep)
        NSGraphicsContext.current?.imageInterpolation = .none
        icon.draw(in:NSRect(x:0,y:0,width:count,height:count))
        NSGraphicsContext.restoreGraphicsState()
        let name="icon_\(n)x\(n)"+(scale==2 ? "@2x":"")+".png"
        try rep.representation(using:.png,properties:[:])!.write(to:folder.appendingPathComponent(name))
    }
}
