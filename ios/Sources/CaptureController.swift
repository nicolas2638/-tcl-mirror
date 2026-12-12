import Foundation
import Combine
import ScreenCaptureKit
import CoreMedia
import Network

final class CaptureController:NSObject,ObservableObject,SCContentSharingPickerObserver,SCStreamDelegate {
    @Published var status="Prêt à associer la TV."
    @Published var busy=false
    private var transport:Transport?
    private var stream:SCStream?
    private var pipeline:CapturePipeline?
    private var longEdge=1920,fps=30
    private var captureAudio=true
    private var generation=UUID()
    private var observing=false

    func begin(endpoint:NWEndpoint,code:String,longEdge:Int,fps:Int,audio:Bool){
        guard !busy else{return};busy=true;status="Association à la TV…";generation=UUID();let token=generation
        self.longEdge=longEdge;self.fps=fps;captureAudio=audio
        let transport=Transport();self.transport=transport
        transport.onError={[weak self] message in DispatchQueue.main.async{guard let self=self,self.generation==token else{return};self.stop(message:message)}}
        transport.onReady={[weak self] in DispatchQueue.main.async{
            guard let self=self,self.generation==token else{return}
            let picker=SCContentSharingPicker.shared
            if !self.observing{picker.add(self);self.observing=true}
            var configuration=SCContentSharingPickerConfiguration();configuration.showsMicrophoneControl=false
            picker.defaultConfiguration=configuration;picker.isActive=true;self.status="Autorise le partage de l’écran dans la fenêtre iOS.";picker.present()
        }}
        transport.connect(endpoint:endpoint,code:code)
    }
    func contentSharingPicker(_ picker:SCContentSharingPicker,didUpdateWith filter:SCContentFilter,for stream:SCStream?){DispatchQueue.main.async{[weak self] in self?.start(filter)}}
    func contentSharingPicker(_ picker:SCContentSharingPicker,didCancelFor stream:SCStream?){DispatchQueue.main.async{[weak self] in self?.stop(message:"Partage annulé.")}}
    func contentSharingPickerStartDidFailWithError(_ error:Error){DispatchQueue.main.async{[weak self] in self?.stop(message:error.localizedDescription)}}
    private func start(_ filter:SCContentFilter){
        guard busy,stream==nil,let transport=transport else{return}
        let token=generation
        let rect=filter.contentRect;guard rect.width>0,rect.height>0 else{stop(message:"Dimensions de capture indisponibles.");return}
        let scale=Double(longEdge)/Double(max(rect.width,rect.height))
        let config=SCStreamConfiguration();config.width=max(16,Int(Double(rect.width)*scale)/2*2);config.height=max(16,Int(Double(rect.height)*scale)/2*2)
        // minimumFrameInterval and queueDepth are unavailable on iOS.
        // CapturePipeline limits video submissions to the selected frame rate;
        // audio samples continue through their independent branch below.
        config.capturesAudio=captureAudio;config.sampleRate=48000;config.channelCount=2
        let output=CapturePipeline(fps:fps,bitrate:longEdge==1280 ? 4_000_000:8_000_000,transport:transport,fail:{[weak self] message in DispatchQueue.main.async{guard let self=self,self.generation==token else{return};self.stop(message:message)}})
        pipeline=output
        let stream=SCStream(filter:filter,configuration:config,delegate:self);self.stream=stream
        do{
            try stream.addStreamOutput(output,type:.screen,sampleHandlerQueue:output.queue)
            if captureAudio{try stream.addStreamOutput(output,type:.audio,sampleHandlerQueue:output.queue)}
        }catch{stop(message:error.localizedDescription);return}
        Task { @MainActor in
            do{try await stream.startCapture();guard self.generation==token else{try? await stream.stopCapture();return};self.status="Écran partagé · H.264 · flux chiffré"}
            catch{if self.generation==token{self.stop(message:error.localizedDescription)}}
        }
    }
    func stream(_ stream:SCStream,didStopWithError error:Error){DispatchQueue.main.async{[weak self] in guard let self=self,self.stream===stream else{return};self.stop(message:error.localizedDescription)}}
    func stop(message:String="Partage arrêté."){
        generation=UUID();busy=false;status=message;let previous=stream;stream=nil;let oldPipeline=pipeline;pipeline=nil
        if observing{let picker=SCContentSharingPicker.shared;picker.remove(self);picker.isActive=false;observing=false}
        let oldTransport=transport;transport=nil;oldTransport?.close()
        // A retained pipeline is closed on its own serial queue after capture stops.
        Task { @MainActor in
            try? await previous?.stopCapture()
            oldPipeline?.close()
        }
    }
}

/// Each capture owns its encoder and transport, avoiding callbacks from an old
/// stream being delivered to a newly paired receiver.
private final class CapturePipeline:NSObject,SCStreamOutput {
    let queue=DispatchQueue(label:"mirror.samples",qos:.userInteractive)
    private let video:VideoEncoder
    private let audio=AudioEncoder()
    private let transport:Transport
    private let fps:Int
    private let fail:(String)->Void
    private var lastVideo = -Double.infinity
    private var closed=false
    init(fps:Int,bitrate:Int,transport:Transport,fail:@escaping(String)->Void){
        self.fps=fps;self.transport=transport;self.fail=fail
        video=VideoEncoder(fps:fps,bitrate:bitrate,send:{type,pts,data in transport.send(type:type,pts:pts,payload:data)},fail:fail)
        super.init()
    }
    func stream(_ stream:SCStream,didOutputSampleBuffer sample:CMSampleBuffer,of type:SCStreamOutputType){
        guard !closed,CMSampleBufferIsValid(sample)else{return}
        if type == .screen {
            let pts=CMTimeGetSeconds(CMSampleBufferGetPresentationTimeStamp(sample))
            guard pts.isFinite,pts-lastVideo>=0.95/Double(fps)else{return}
            lastVideo=pts;video.encode(sample)
        }else if type == .audio {
            do{let bytes=try audio.encode(sample);let pts=CMTimeGetSeconds(CMSampleBufferGetPresentationTimeStamp(sample));if !bytes.isEmpty,pts.isFinite,pts>=0{transport.send(type:4,pts:UInt64(pts*1_000_000),payload:bytes)}}
            catch{fail("Capture audio impossible : "+error.localizedDescription)}
        }
    }
    func close(){queue.async{self.closed=true;self.video.close()}}
}
