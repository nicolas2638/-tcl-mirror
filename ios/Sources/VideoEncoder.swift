import Foundation
import VideoToolbox
import CoreMedia

final class VideoEncoder {
    private var session:VTCompressionSession?
    private var width=0,height=0
    private var sentConfig=false
    // A temporary VideoToolbox failure during an app transition need not end
    // the authenticated TV session. Retry on the sample queue, not the callback.
    private let failureLock=NSLock()
    private var callbackFailure:OSStatus?
    private var retryStarted:TimeInterval?
    private var retryAfter:TimeInterval=0
    private var terminalFailure=false
    private let fps:Int,bitrate:Int
    private let highProfile:Bool
    private let send:(UInt8,UInt64,Data)->Void
    private let format:(Int,Int)->Void
    private let fail:(String)->Void
    init(fps:Int,bitrate:Int,highProfile:Bool,send:@escaping(UInt8,UInt64,Data)->Void,format:@escaping(Int,Int)->Void,fail:@escaping(String)->Void){
        self.fps=fps;self.bitrate=bitrate;self.highProfile=highProfile;self.send=send;self.format=format;self.fail=fail
    }
    func encode(_ sample:CMSampleBuffer){
        guard !terminalFailure else{return}
        failureLock.lock()
        let deferredFailure=callbackFailure;callbackFailure=nil
        failureLock.unlock()
        if let status=deferredFailure{
            if !recover(status){encodingError("Échec de l’encodage vidéo",status:status)}
            return
        }
        guard ProcessInfo.processInfo.systemUptime>=retryAfter else{return}
        guard let pixel=CMSampleBufferGetImageBuffer(sample)else{return}
        let w=CVPixelBufferGetWidth(pixel),h=CVPixelBufferGetHeight(pixel)
        guard w>=16,h>=16,w<=3840,h<=(highProfile ? 2160:1920),w*h<=3840*2160 else{
            fail("Dimensions vidéo refusées (\(w) × \(h)). Essaie 1080p à 30 images/s.");return
        }
        if session==nil||w != width||h != height {
            close();width=w;height=h;sentConfig=false
            var created:VTCompressionSession?
            // Do not fall back to CPU encoding for the 4K option. If this
            // hardware cannot encode the requested size, report it explicitly.
            let specification:CFDictionary?=highProfile ? [kVTVideoEncoderSpecification_RequireHardwareAcceleratedVideoEncoder:true] as CFDictionary:nil
            let status=VTCompressionSessionCreate(allocator:kCFAllocatorDefault,width:Int32(w),height:Int32(h),codecType:kCMVideoCodecType_H264,encoderSpecification:specification,imageBufferAttributes:nil,compressedDataAllocator:nil,outputCallback:{ref,_,status,flags,sample in
                guard let ref=ref else{return};let encoder=Unmanaged<VideoEncoder>.fromOpaque(ref).takeUnretainedValue()
                guard status==noErr else{
                    // Callback can arrive on another thread. Never invalidate
                    // the VT session from within its own callback.
                    encoder.failureLock.lock()
                    encoder.callbackFailure=status
                    encoder.failureLock.unlock()
                    return
                }
                if flags.contains(.frameDropped){return}
                guard let sample=sample else{encoder.encodingError("L’encodeur n’a pas fourni d’image");return};encoder.output(sample)
            },refcon:Unmanaged.passUnretained(self).toOpaque(),compressionSessionOut:&created)
            guard status==noErr,let created=created else{
                if !recover(status){encodingError("Encodeur H.264 indisponible pour cette définition",status:status)}
                return
            };session=created
            let profile=highProfile ? kVTProfileLevel_H264_High_AutoLevel:kVTProfileLevel_H264_Baseline_AutoLevel
            let properties:[CFString:Any]=[kVTCompressionPropertyKey_RealTime:true,kVTCompressionPropertyKey_AllowFrameReordering:false,kVTCompressionPropertyKey_ProfileLevel:profile,kVTCompressionPropertyKey_AverageBitRate:bitrate,kVTCompressionPropertyKey_ExpectedFrameRate:fps,kVTCompressionPropertyKey_MaxKeyFrameInterval:fps,kVTCompressionPropertyKey_MaxKeyFrameIntervalDuration:1]
            let propertyStatus=VTSessionSetProperties(created,propertyDictionary:properties as CFDictionary)
            guard propertyStatus==noErr else{encodingError("Réglages H.264 refusés",status:propertyStatus);close();return}
            let prepareStatus=VTCompressionSessionPrepareToEncodeFrames(created)
            guard prepareStatus==noErr else{
                if !recover(prepareStatus){encodingError("Préparation de l’encodeur impossible",status:prepareStatus);close()}
                return
            }
        }
        guard let session=session else{return}
        let status=VTCompressionSessionEncodeFrame(session,imageBuffer:pixel,presentationTimeStamp:CMSampleBufferGetPresentationTimeStamp(sample),duration:CMTime(value:1,timescale:Int32(fps)),frameProperties:nil,sourceFrameRefcon:nil,infoFlagsOut:nil)
        if status != noErr{
            if !recover(status){encodingError("L’encodeur ne peut pas traiter cette image",status:status)}
        }else{
            // A successful submission is progress; allow a new bounded recovery
            // after the encoder has had time to operate normally.
            if let started=retryStarted,ProcessInfo.processInfo.systemUptime-started>8{
                retryStarted=nil
            }
        }
    }
    private func recover(_ status:OSStatus)->Bool{
        guard status==kVTInvalidSessionErr || status==kVTVideoEncoderNotAvailableNowErr else{return false}
        let now=ProcessInfo.processInfo.systemUptime
        let started=retryStarted ?? now
        retryStarted=started
        guard now-started<5 else{terminalFailure=true;return false}
        close()
        // Discard errors from callbacks drained by closing the old encoder.
        failureLock.lock();callbackFailure=nil;failureLock.unlock()
        sentConfig=false
        retryAfter=now+0.35
        return true
    }
    private func encodingError(_ reason:String,status:OSStatus?=nil){
        let detail=status.map{" · code \($0)"} ?? ""
        fail("\(reason) (\(width) × \(height), \(fps) images/s cibles\(detail)). Essaie 1080p à 30 images/s.")
    }
    private func output(_ sample:CMSampleBuffer){
        guard let format=CMSampleBufferGetFormatDescription(sample),let block=CMSampleBufferGetDataBuffer(sample)else{return}
        if !sentConfig {
            var sps:UnsafePointer<UInt8>?,pps:UnsafePointer<UInt8>?;var spsN=0,ppsN=0,count=0;var header:Int32=0
            guard CMVideoFormatDescriptionGetH264ParameterSetAtIndex(format,parameterSetIndex:0,parameterSetPointerOut:&sps,parameterSetSizeOut:&spsN,parameterSetCountOut:&count,nalUnitHeaderLengthOut:&header)==noErr,
                  CMVideoFormatDescriptionGetH264ParameterSetAtIndex(format,parameterSetIndex:1,parameterSetPointerOut:&pps,parameterSetSizeOut:&ppsN,parameterSetCountOut:nil,nalUnitHeaderLengthOut:nil)==noErr,
                  let sps=sps,let pps=pps,header==4 else{fail("Format H.264 incompatible.");return}
            // PIN protocol v2 includes the target frame rate so the receiver
            // can validate the actual size/rate against its AVC decoder.
            var config=Data();config.u32(UInt32(width));config.u32(UInt32(height));config.u32(UInt32(fps));config.u32(UInt32(spsN+4));config.append(contentsOf:[0,0,0,1]);config.append(sps,count:spsN);config.u32(UInt32(ppsN+4));config.append(contentsOf:[0,0,0,1]);config.append(pps,count:ppsN);send(2,0,config);sentConfig=true
            self.format(width,height)
        }
        let length=CMBlockBufferGetDataLength(block)
        guard length>0 else{encodingError("L’encodeur a produit une image vide");return}
        var source=Data(count:length)
        let result=source.withUnsafeMutableBytes{CMBlockBufferCopyDataBytes(block,atOffset:0,dataLength:length,destination:$0.baseAddress!)}
        guard result==noErr else{encodingError("Lecture de l’image encodée impossible",status:result);return}
        var annex=Data(),offset=0
        while offset+4<=source.count {
            let size=source[offset..<offset+4].reduce(0){($0<<8)|Int($1)};offset+=4
            guard size>0,offset+size<=source.count else{fail("Image H.264 invalide.");return}
            annex.append(contentsOf:[0,0,0,1]);annex.append(source[offset..<offset+size]);offset+=size
        }
        guard offset==source.count,!annex.isEmpty else{encodingError("Image H.264 incomplète");return}
        let seconds=CMTimeGetSeconds(CMSampleBufferGetPresentationTimeStamp(sample))
        guard seconds.isFinite,seconds>=0 else{return};send(3,UInt64(seconds*1_000_000),annex)
    }
    func close(){if let session=session{VTCompressionSessionCompleteFrames(session,untilPresentationTimeStamp:.invalid);VTCompressionSessionInvalidate(session)};session=nil}
    deinit{close()}
}
