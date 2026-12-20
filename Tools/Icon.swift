import Foundation
import CoreGraphics
import ImageIO

let space = CGColorSpaceCreateDeviceRGB()
let ctx = CGContext(data:nil,width:1024,height:1024,bitsPerComponent:8,bytesPerRow:4096,space:space,
                    bitmapInfo:CGImageAlphaInfo.noneSkipLast.rawValue)!
let fill = CGGradient(colorsSpace:space, colors:[CGColor(red:0.13,green:0.23,blue:0.36,alpha:1),
                  CGColor(red:0.035,green:0.04,blue:0.11,alpha:1)] as CFArray, locations:nil)!
ctx.drawLinearGradient(fill,start:CGPoint(x:120,y:960),end:CGPoint(x:904,y:64),
                       options:[.drawsBeforeStartLocation,.drawsAfterEndLocation])
let center = CGPoint(x:512,y:512)
let mint = CGColor(red:0.39,green:0.96,blue:0.81,alpha:1)
let glow = CGGradient(colorsSpace:space,colors:[mint.copy(alpha:0.32)!,mint.copy(alpha:0)!] as CFArray,locations:nil)!
ctx.drawRadialGradient(glow,startCenter:center,startRadius:0,endCenter:center,endRadius:495,options:[])
ctx.saveGState()
ctx.translateBy(x:512,y:512)
ctx.rotate(by:.pi/7.5)
for (i,width) in [CGFloat(430),CGFloat(632),CGFloat(858)].enumerated() {
    ctx.setStrokeColor(mint.copy(alpha:[CGFloat(0.90),0.66,0.43][i])!)
    ctx.setLineWidth(20-CGFloat(i)*3)
    ctx.strokeEllipse(in:CGRect(x:-width/2,y:-width*0.306,width:width,height:width*0.612))
}
ctx.restoreGState()
ctx.setFillColor(mint)
ctx.fillEllipse(in:CGRect(x:337,y:337,width:350,height:350))
let ink = CGColor(red:0.025,green:0.065,blue:0.125,alpha:1)
ctx.setFillColor(ink)
ctx.setStrokeColor(ink)
ctx.setLineWidth(35)
ctx.setLineJoin(.round)
ctx.move(to:CGPoint(x:466,y:589))
ctx.addLine(to:CGPoint(x:597,y:512))
ctx.addLine(to:CGPoint(x:466,y:435))
ctx.closePath()
ctx.drawPath(using:.fillStroke)
let file = URL(fileURLWithPath:"App/Assets.xcassets/AppIcon.appiconset/Icon.png")
let dest = CGImageDestinationCreateWithURL(file as CFURL,"public.png" as CFString,1,nil)!
CGImageDestinationAddImage(dest,ctx.makeImage()!,nil)
precondition(CGImageDestinationFinalize(dest))
