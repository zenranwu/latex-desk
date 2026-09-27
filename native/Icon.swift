import Cocoa
let directory=CommandLine.arguments[1]
try FileManager.default.createDirectory(atPath:directory,withIntermediateDirectories:true)
for size in [16,32,128,256,512] {
 for scale in [1,2] {
  let n=size*scale
  let image=NSImage(size:NSSize(width:n,height:n)); image.lockFocus()
  NSColor(calibratedRed:0.94,green:0.96,blue:0.98,alpha:1).setFill();NSBezierPath(roundedRect:NSRect(x:0,y:0,width:n,height:n),xRadius:CGFloat(n)*0.22,yRadius:CGFloat(n)*0.22).fill()
  NSColor(calibratedRed:0.13,green:0.24,blue:0.34,alpha:1).setFill();NSBezierPath(roundedRect:NSRect(x:CGFloat(n)*0.17,y:CGFloat(n)*0.13,width:CGFloat(n)*0.66,height:CGFloat(n)*0.74),xRadius:CGFloat(n)*0.045,yRadius:CGFloat(n)*0.045).fill()
  let text="TₑX" as NSString
  let attrs:[NSAttributedString.Key:Any]=[.font:NSFont(name:"Baskerville",size:CGFloat(n)*0.30) ?? NSFont.systemFont(ofSize:CGFloat(n)*0.3),.foregroundColor:NSColor.white]
  let s=text.size(withAttributes:attrs);text.draw(at:NSPoint(x:(CGFloat(n)-s.width)/2,y:CGFloat(n)*0.40),withAttributes:attrs)
  NSColor(calibratedRed:0.57,green:0.75,blue:0.74,alpha:1).setFill();NSBezierPath(rect:NSRect(x:CGFloat(n)*0.29,y:CGFloat(n)*0.29,width:CGFloat(n)*0.42,height:CGFloat(n)*0.025)).fill()
  image.unlockFocus()
  let bitmap=NSBitmapImageRep(data:image.tiffRepresentation!)!
  let suffix=scale==2 ? "@2x" : ""
  try bitmap.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:directory+"/icon_\(size)x\(size)\(suffix).png"))
 }
}
// ICNS stores modern PNG representations directly; no IconServices daemon is needed.
var payload=Data()
func big(_ value:Int)->Data { var n=UInt32(value).bigEndian; return Data(bytes:&n,count:4) }
for (type,file) in [("icp4","icon_16x16.png"),("icp5","icon_32x32.png"),("ic07","icon_128x128.png"),("ic08","icon_256x256.png"),("ic09","icon_512x512.png"),("ic10","icon_512x512@2x.png")] {
 let png=try Data(contentsOf:URL(fileURLWithPath:directory+"/"+file))
 payload.append(type.data(using:.ascii)!);payload.append(big(png.count+8));payload.append(png)
}
var icns="icns".data(using:.ascii)!;icns.append(big(payload.count+8));icns.append(payload)
try icns.write(to:URL(fileURLWithPath:directory+"/../AppIcon.icns"))
