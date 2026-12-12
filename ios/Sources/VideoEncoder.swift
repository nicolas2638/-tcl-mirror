import Foundation
import VideoToolbox
import CoreMedia

final class VideoEncoder {
    private var session:VTCompressionSession?
    private var width=0,height=0
    private var sentConfig=false
    private let fps:Int,bitrate:Int
    private let send:(UInt8,UInt64,Data)->Void
    private let fail:(String)->Void
    init(fps:Int,bitrate:Int,send:@escaping(UInt8,UInt64,Data)->Void,fail:@escaping(String)->Void){self.fps=fps;self.bitrate=bitrate;self.send=send;self.fail=fail}
    func encode(_ sample:CMSampleBuffer){
        guard let pixel=CMSampleBufferGetImageBuffer(sample)else{return}
        let w=CVPixelBufferGetWidth(pixel),h=CVPixelBufferGetHeight(pixel)
        if session==nil||w != width||h != height {
            close();width=w;height=h;sentConfig=false
            var created:VTCompressionSession?
            let status=VTCompressionSessionCreate(allocator:kCFAllocatorDefault,width:Int32(w),height:Int32(h),codecType:kCMVideoCodecType_H264,encoderSpecification:nil,imageBufferAttributes:nil,compressedDataAllocator:nil,outputCallback:{ref,_,status,_,sample in
                guard let ref=ref else{return};let encoder=Unmanaged<VideoEncoder>.fromOpaque(ref).takeUnretainedValue()
                guard status==noErr,let sample=sample else{encoder.fail("Échec de l’encodage vidéo.");return};encoder.output(sample)
            },refcon:Unmanaged.passUnretained(self).toOpaque(),compressionSessionOut:&created)
            guard status==noErr,let created=created else{fail("Encodeur H.264 indisponible.");return};session=created
            let properties:[CFString:Any]=[kVTCompressionPropertyKey_RealTime:true,kVTCompressionPropertyKey_AllowFrameReordering:false,kVTCompressionPropertyKey_ProfileLevel:kVTProfileLevel_H264_Baseline_AutoLevel,kVTCompressionPropertyKey_AverageBitRate:bitrate,kVTCompressionPropertyKey_ExpectedFrameRate:fps,kVTCompressionPropertyKey_MaxKeyFrameInterval:fps,kVTCompressionPropertyKey_MaxKeyFrameIntervalDuration:1]
            guard VTSessionSetProperties(created,propertyDictionary:properties as CFDictionary)==noErr,
                  VTCompressionSessionPrepareToEncodeFrames(created)==noErr else{fail("Configuration de l’encodeur refusée.");close();return}
        }
        guard let session=session else{return}
        let status=VTCompressionSessionEncodeFrame(session,imageBuffer:pixel,presentationTimeStamp:CMSampleBufferGetPresentationTimeStamp(sample),duration:CMTime(value:1,timescale:Int32(fps)),frameProperties:nil,sourceFrameRefcon:nil,infoFlagsOut:nil)
        if status != noErr{fail("L’encodeur ne peut pas traiter l’image.")}
    }
    private func output(_ sample:CMSampleBuffer){
        guard let format=CMSampleBufferGetFormatDescription(sample),let block=CMSampleBufferGetDataBuffer(sample)else{return}
        if !sentConfig {
            var sps:UnsafePointer<UInt8>?,pps:UnsafePointer<UInt8>?;var spsN=0,ppsN=0,count=0;var header:Int32=0
            guard CMVideoFormatDescriptionGetH264ParameterSetAtIndex(format,parameterSetIndex:0,parameterSetPointerOut:&sps,parameterSetSizeOut:&spsN,parameterSetCountOut:&count,nalUnitHeaderLengthOut:&header)==noErr,
                  CMVideoFormatDescriptionGetH264ParameterSetAtIndex(format,parameterSetIndex:1,parameterSetPointerOut:&pps,parameterSetSizeOut:&ppsN,parameterSetCountOut:nil,nalUnitHeaderLengthOut:nil)==noErr,
                  let sps=sps,let pps=pps,header==4 else{fail("Format H.264 incompatible.");return}
            var config=Data();config.u32(UInt32(width));config.u32(UInt32(height));config.u32(UInt32(spsN+4));config.append(contentsOf:[0,0,0,1]);config.append(sps,count:spsN);config.u32(UInt32(ppsN+4));config.append(contentsOf:[0,0,0,1]);config.append(pps,count:ppsN);send(2,0,config);sentConfig=true
        }
        let length=CMBlockBufferGetDataLength(block);var source=Data(count:length)
        let result=source.withUnsafeMutableBytes{CMBlockBufferCopyDataBytes(block,atOffset:0,dataLength:length,destination:$0.baseAddress!)}
        guard result==noErr else{return}
        var annex=Data(),offset=0
        while offset+4<=source.count {
            let size=source[offset..<offset+4].reduce(0){($0<<8)|Int($1)};offset+=4
            guard size>0,offset+size<=source.count else{fail("Image H.264 invalide.");return}
            annex.append(contentsOf:[0,0,0,1]);annex.append(source[offset..<offset+size]);offset+=size
        }
        let seconds=CMTimeGetSeconds(CMSampleBufferGetPresentationTimeStamp(sample))
        guard seconds.isFinite,seconds>=0 else{return};send(3,UInt64(seconds*1_000_000),annex)
    }
    func close(){if let session=session{VTCompressionSessionCompleteFrames(session,untilPresentationTimeStamp:.invalid);VTCompressionSessionInvalidate(session)};session=nil}
    deinit{close()}
}
