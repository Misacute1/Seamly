
import SwiftUI
import PhotosUI
@main struct StitchApp: App { var body: some Scene { WindowGroup { ContentView() } } }
struct ContentView: View {
 @State var items:[PhotosPickerItem]=[]
 @State var result:UIImage?
 @State var busy=false
 var body: some View {
  NavigationStack { VStack(spacing:16) {
   if let r=result { Image(uiImage:r).resizable().scaledToFit() } else { Text("选多张有重叠的截图自动拼长图 无广告无水印") }
   PhotosPicker(selection:$items,matching:.images){Text("选择截图").font(.title3)}
   if busy { ProgressView() }
   if let r=result { ShareLink(item:Image(uiImage:r),preview:SharePreview("长图",image:Image(uiImage:r))){Text("保存分享")} }
  }.padding().navigationTitle("拼长图")
  .onChange(of:items){_,v in Task{busy=true; var imgs:[UIImage]=[]; for i in v { if let d=try? await i.loadTransferable(type:Data.self), let im=UIImage(data:d){imgs.append(im)} }; result=stitch(imgs); busy=false} }
  }
 }
}
func stitch(_ imgs:[UIImage])->UIImage? {
 guard !imgs.isEmpty else {return nil}
 var offsets=[0]; var total=Int(imgs[0].size.height*imgs[0].scale)
 for i in 1..<imgs.count {
   let ov=overlap(imgs[i-1],imgs[i])
   offsets.append(total-ov); total += Int(imgs[i].size.height*imgs[i].scale)-ov
 }
 let w=Int(imgs[0].size.width*imgs[0].scale)
 UIGraphicsBeginImageContextWithOptions(CGSize(width:w,height:total),true,1)
 for (i,im) in imgs.enumerated(){ im.draw(in:CGRect(x:0,y:offsets[i],width:w,height:Int(im.size.height*im.scale))) }
 let out=UIGraphicsGetImageFromCurrentImageContext(); UIGraphicsEndImageContext(); return out
}
func rows(_ im:UIImage)->[[UInt8]] {
 let w=64; let h=Int(im.size.height/im.size.width*64)
 UIGraphicsBeginImageContext(CGSize(width:w,height:h)); im.draw(in:CGRect(x:0,y:0,width:w,height:h))
 let small=UIGraphicsGetImageFromCurrentImageContext()!; UIGraphicsEndImageContext()
 guard let cg=small.cgImage else {return []}
 var px=[UInt8](repeating:0,count:w*h*4)
 let ctx=CGContext(data:&px,width:w,height:h,bitsPerComponent:8,bytesPerRow:w*4,space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)!
 ctx.draw(cg,in:CGRect(x:0,y:0,width:w,height:h))
 return (0..<h).map{ y in (0..<w).map{ x in px[(y*w+x)*4] } }
}
func overlap(_ a:UIImage,_ b:UIImage)->Int {
 let ra=rows(a), rb=rows(b); guard !ra.isEmpty,!rb.isEmpty else {return 0}
 var best=0; var bestScore=Double.greatestFiniteMagnitude
 let maxOv=min(ra.count,rb.count)*3/4
 for ov in stride(from:20,to:maxOv,by:2){
   var diff=0.0; var n=0
   for y in stride(from:0,to:ov,by:4){ for x in stride(from:0,to:64,by:4){ diff+=abs(Double(ra[ra.count-ov+y][x])-Double(rb[y][x])); n+=1 } }
   let score=diff/Double(max(n,1))
   if score<bestScore{bestScore=score;best=ov}
 }
 let scale=Double(a.size.height*a.scale)/Double(ra.count)
 return bestScore<12 ? Int(Double(best)*scale) : 0
}
