// Standalone artwork for the redistributable edition. Coordinates use a top-left origin.
import AppKit
let out=URL(fileURLWithPath:CommandLine.arguments[1])
let folder=out.appendingPathComponent("Images")
try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
func color(_ rgb:Int)->NSColor {
    NSColor(srgbRed:CGFloat(rgb>>16 & 255)/255,green:CGFloat(rgb>>8 & 255)/255,blue:CGFloat(rgb & 255)/255,alpha:1)
}
func paint(_ name:String,_ w:Int,_ h:Int,_ block:() -> Void) throws {
    let rep=NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:w,pixelsHigh:h,bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0)!
    let ctx=NSGraphicsContext(bitmapImageRep:rep)!.cgContext
    ctx.translateBy(x:0,y:CGFloat(h));ctx.scaleBy(x:1,y:-1)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current=NSGraphicsContext(cgContext:ctx,flipped:true)
    block()
    NSGraphicsContext.restoreGraphicsState()
    try rep.representation(using:.png,properties:[:])!.write(to:folder.appendingPathComponent(name+".png"))
}
func box(_ x:Int,_ y:Int,_ w:Int,_ h:Int,_ rgb:Int,_ round:CGFloat=0) {
    color(rgb).setFill()
    NSBezierPath(roundedRect:NSRect(x:x,y:y,width:w,height:h),xRadius:round,yRadius:round).fill()
}
func label(_ text:String,_ x:Int,_ y:Int,_ size:CGFloat=10,_ c:Int=0xffffff,_ bold:Bool=false) {
    let font=NSFont.monospacedSystemFont(ofSize:size,weight:bold ? .bold:.regular)
    (text as NSString).draw(at:NSPoint(x:x,y:y),withAttributes:[.font:font,.foregroundColor:color(c)])
}
let ink=0x123049,edge=0x46627d,aqua=0x4ee5dc
try paint("rj",20,14) {
    box(0,0,20,14,0xc2d3de);box(1,1,18,12,ink);box(4,3,12,6,0x08131e);box(7,9,6,3,0x08131e)
    for i in 0..<6 {box(4+i*2,3,1,3,0xf7c468)}
}
try paint("serial",37,12) {
    box(0,0,37,12,ink,3);box(1,1,35,10,0xdbebf5,3)
    for y in [3,7] {for i in 0..<8 {box(3+i*4+(y==3 ? 0:2),y,2,2,edge)}}
}
for (name,device) in [("router","2621"),("firewall","PIX") ] {
    try paint(name,225,37) {
        box(0,0,225,37,ink,3);box(1,1,223,35,0x477697,2)
        box(2,19,221,17,0x284c6c);box(0,0,4,37,name=="router" ? aqua:0xffab47)
        label(device,9,6,11,0xffffff,true);box(11,25,4,4,aqua);box(19,25,4,4,0x96d05e)
        if name=="router" {
            label("S0/0",98,4,9);label("S0/1",162,4,9);label("AUX",124,22,9)
        } else {label("E2",90,5);label("FO",164,5)}
        label(name=="router" ? "F0":"E0",62,22);label(name=="router" ? "F1":"E1",105,22)
        label("CON",186,22,9)
        for (x,y,w,h) in [(41,21,20,14),(84,21,20,14),(164,21,20,14),(123,5,37,12),(name=="router" ? 59:67,name=="router" ? 5:4,name=="router" ? 37:20,name=="router" ? 12:14)] {
            box(x,y,w,h,0x0d3843);box(x+2,y+2,w-4,h-4,0x31cb98)
        }
    }
}
for name in ["l2","l3"] {
    try paint(name,221,33) {
        box(0,0,221,33,ink,3);box(1,1,219,31,name=="l2" ? 0x175d79:0x325386,2)
        label(name=="l2" ? "2900":"3550",5,7,11,0xffffff,true)
        for i in 0..<4 {box(6+6*i,22,4,3,i==0 ? aqua:0x87adcc)}
        for i in 0..<8 {let x=39+i*21;label("F0/\(i+1)",x,4,8);box(x,17,20,14,0x39cc9e)}
    }
}
try paint("host",32,32) {
    box(12,19,8,6,edge);box(8,23,16,2,ink)
    box(1,1,30,21,ink,3);box(3,3,26,16,0x73cbec);box(4,4,24,14,0x2484b3)
    label(">_",6,5,9);box(26,20,2,1,aqua)
    box(0,26,32,5,edge,1);for i in 1...9 {box(1+i*3,27,2,2,0xbcd0d9)}
}
try paint("cloud",113,67) {
    for r in [NSRect(x:2,y:21,width:58,height:41),NSRect(x:27,y:4,width:59,height:55),NSRect(x:57,y:19,width:54,height:43),NSRect(x:20,y:24,width:70,height:39)] {
        color(0xc4e0f3).setFill();NSBezierPath(ovalIn:r).fill()
    }
    label("Internet",28,22,12,ink,true)
}
// Build the application icon at full size before iconutil downsamples the variants.
try paint("app",1024,1024) {
    box(54,54,916,916,ink,201)
    box(74,74,876,876,0x155a82,188)
    box(232,288,560,56,aqua);box(232,680,560,56,aqua)
    box(236,306,56,412,aqua);box(732,306,56,412,aqua)
    box(488,311,48,400,aqua)
    for x in [180,428,676] {for y in [221,615] {
        box(x,y,168,186,ink,32);box(x+14,y+14,140,158,0xeff9ff,23)
        box(x+34,y+42,100,58,0x15718b,7);box(x+63,y+113,42,18,ink)
    }}
}
