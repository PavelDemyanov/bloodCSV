import AppKit

let root=CommandLine.arguments[1]
let dir=root+"/bloodCSV.iconset"
try FileManager.default.createDirectory(atPath:dir,withIntermediateDirectories:true)
func color(_ n:Int, _ a:Double=1) -> NSColor {
    NSColor(srgbRed:CGFloat(n>>16)/255,green:CGFloat((n>>8)&255)/255,blue:CGFloat(n&255)/255,alpha:a)
}
func rect(_ x:CGFloat,_ y:CGFloat,_ w:CGFloat,_ h:CGFloat,_ r:CGFloat) -> NSBezierPath {
    NSBezierPath(roundedRect:NSRect(x:x,y:y,width:w,height:h),xRadius:r,yRadius:r)
}
func fill(_ p:NSBezierPath,_ c:NSColor){c.setFill();p.fill()}
func line(_ p:NSBezierPath,_ c:NSColor,_ width:CGFloat){c.setStroke();p.lineWidth=width;p.stroke()}
func point(_ x:CGFloat, _ y:CGFloat)->NSPoint{NSPoint(x:x,y:y)}
func art(_ size:Int) -> Data {
    let bitmap=NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:size,pixelsHigh:size,bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0)!
    let ctx=NSGraphicsContext(bitmapImageRep:bitmap)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current=ctx
    ctx.cgContext.scaleBy(x:CGFloat(size)/1024,y:CGFloat(size)/1024)
    ctx.cgContext.setShouldAntialias(true)
    let tile=rect(100,100,824,824,191)
    NSGraphicsContext.saveGraphicsState()
    let shadow=NSShadow()
    shadow.shadowOffset=NSSize(width:0,height:-19)
    shadow.shadowBlurRadius=24
    shadow.shadowColor=color(0x051b45,0.28)
    shadow.set()
    fill(tile,color(0x165bd0))
    NSGraphicsContext.restoreGraphicsState()
    NSGradient(colors:[color(0x1446bc),color(0x1465df),color(0x2483f5),color(0x4ab3ff)])!.draw(in:tile,angle:73)
    NSGraphicsContext.saveGraphicsState()
    tile.addClip()
    let shine=NSGradient(starting:color(0x9befff,0.34),ending:color(0xd0ffff,0))!
    shine.draw(fromCenter:point(226,865),radius:0,toCenter:point(210,850),radius:575,options:[])
    let wave=NSBezierPath()
    wave.move(to:point(50,108));wave.line(to:point(50,390))
    wave.curve(to:point(980,540),controlPoint1:point(440,50),controlPoint2:point(682,755))
    wave.line(to:point(980,70));wave.close()
    NSGradient(starting:color(0x0331af,0.46),ending:color(0x1526a3,0.08))!.draw(in:wave,angle:30)
    NSGraphicsContext.restoreGraphicsState()
    line(rect(104,104,816,816,187),color(0xffffff,0.28),7)
    let page=rect(218,244,588,536,77)
    NSGraphicsContext.saveGraphicsState()
    shadow.shadowBlurRadius=23;shadow.shadowOffset=NSSize(width:0,height:-15);shadow.shadowColor=color(0x021971,0.42);shadow.set()
    fill(page,color(0xd3eeff))
    NSGraphicsContext.restoreGraphicsState()
    NSGradient(starting:color(0xc9e7ff),ending:color(0xffffff))!.draw(in:page,angle:90)
    let x:[CGFloat]=[258,391,591]
    let w:[CGFloat]=[108,175,175]
    for i in 0..<3 {
        for j in 0..<3 {
            let y=CGFloat(294+j*112)
            let cell=rect(x[i],y,w[i],87,15)
            fill(cell,color(i==0 ? 0x7dbaff : 0x246adc, j==0 ? 0.9:1))
        }
    }
    fill(rect(258,635,508,100,28),color(0x193fa4))
    for k in 0..<3 {
        let p=NSBezierPath()
        p.move(to:point(233,322-CGFloat(k)*12))
        p.curve(to:point(849,450-CGFloat(k)*18),controlPoint1:point(454,140-CGFloat(k)*12),controlPoint2:point(630,555-CGFloat(k)*14))
        p.lineWidth=78;p.lineCapStyle = .round
        if k==0 {p.lineWidth=115;color(0x1854c4).setStroke();p.stroke()}
        else if k==1 {color(0x25dabe).setStroke();p.stroke()}
        else {p.lineWidth=14;color(0x54fcd4,0.55).setStroke();p.stroke()}
    }
    NSGraphicsContext.restoreGraphicsState()
    return bitmap.representation(using:.png,properties:[:])!
}
for n in [16,32,128,256,512] {
    for s in 1...2 {
        let data=art(n*s)
        try data.write(to:URL(fileURLWithPath:"\(dir)/icon_\(n)x\(n)\(s==1 ? "" : "@2x").png"))
    }
}
