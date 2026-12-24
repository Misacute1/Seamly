
import SwiftUI
import PhotosUI
import Vision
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
 guard let ca=a.cgImage, let cb=b.cgImage else {return 0}
 let req=VNTranslationalImageRegistrationRequest(targetedCGImage:cb)
 let handler=VNImageRequestHandler(cgImage:ca)
 try? handler.perform([req])
 guard let obs=req.results?.first as? VNImageTranslationAlignmentObservation else {return 0}
 let ty=obs.alignmentTransform.ty
 // ty in normalized? Vision returns pixels for cgImage handler
 let h=Double(ca.height)
 var ov=h-abs(Double(ty))
 if ov<0 || ov>h { ov=h-abs(Double(ty))*h }
 return (ov>50 && ov<h*0.9) ? Int(ov) : 0
}
