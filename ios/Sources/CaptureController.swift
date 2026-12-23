import Foundation
import Combine
import ScreenCaptureKit
import CoreMedia
import Network

final class CaptureController:NSObject,ObservableObject,SCContentSharingPickerObserver,SCStreamDelegate {
    @Published var status="Prêt à associer la TV."
    @Published var busy=false
    @Published private(set) var lastDiagnostic=UserDefaults.standard.string(forKey:"mirrorLastDiagnostic") ?? ""
    private var awaitingPicker=false
    private var inBackground=false
    private var didStartCapture=false
    private var audioWarning=false
    private var transport:Transport?
    private var stream:SCStream?
    private var pipeline:CapturePipeline?
    private var longEdge=1920,fps=30
    private var captureAudio=true
    private var generation=UUID()
    private var observing=false
    private var videoDescription:String?
    private var receiverCapabilities:ReceiverCapabilities?
    private var fallbackDescription:String?

    func begin(endpoint:NWEndpoint,code:String,longEdge:Int,fps:Int,audio:Bool){
        guard !busy else{return}
        guard [1280,1920,3840].contains(longEdge),[30,60].contains(fps)else{
            status="Choisis 720p, 1080p ou 4K, à 30 ou 60 images/s. Le 120 images/s n’est pas validé avec cette TV.";return
        }
        busy=true;status="Association à la TV…";generation=UUID();let token=generation;videoDescription=nil;receiverCapabilities=nil;fallbackDescription=nil;awaitingPicker=false;didStartCapture=false;audioWarning=false
        // The signed and installed bundle must still declare the capture mode.
        guard (Bundle.main.object(forInfoDictionaryKey:"UIBackgroundModes") as? [String])?.contains("screen-capture")==true else {
            stop(message:"Mode screen-capture absent du fichier installé. Vérifie la signature de l’IPA.",origin:"Configuration iOS");return
        }
        self.longEdge=longEdge;self.fps=fps;captureAudio=audio
        let transport=Transport();self.transport=transport
        transport.onError={[weak self] message in DispatchQueue.main.async{guard let self=self,self.generation==token else{return};self.stop(message:message,origin:"Connexion TV")}}
        transport.onReady={[weak self] capabilities in DispatchQueue.main.async{
            guard let self=self,self.generation==token else{return}
            guard self.selectVideoMode(capabilities)else{return}
            let picker=SCContentSharingPicker.shared
            if !self.observing{picker.add(self);self.observing=true}
            var configuration=SCContentSharingPickerConfiguration();configuration.showsMicrophoneControl=false;configuration.showsCameraControl=false
            // On iOS, present() starts the full-display flow; do not use
            // presentForCurrentApplication(), which stops at the app boundary.
            self.awaitingPicker=true
            picker.defaultConfiguration=configuration;picker.isActive=true;self.status=(self.fallbackDescription.map{$0+" "} ?? "")+"Autorise le partage de l’écran entier dans la fenêtre iOS.";picker.present()
        }}
        transport.connect(endpoint:endpoint,code:code)
    }
    func contentSharingPicker(_ picker:SCContentSharingPicker,didUpdateWith filter:SCContentFilter,for stream:SCStream?){
        DispatchQueue.main.async{[weak self] in
            guard let self=self,self.busy,self.awaitingPicker,self.stream==nil,stream==nil else{return}
            self.awaitingPicker=false
            self.start(filter)
        }
    }
    func contentSharingPicker(_ picker:SCContentSharingPicker,didCancelFor stream:SCStream?){
        DispatchQueue.main.async{[weak self] in
            // Cancellation of a picker selection is not a request to stop an
            // already running capture. Actual system termination is handled
            // by SCStreamDelegate.didStopWithError below.
            guard let self=self,self.busy,self.awaitingPicker,self.stream==nil,stream==nil else{return}
            self.stop(message:"Sélection du partage annulée.",origin:"Sélecteur iOS")
        }
    }
    func contentSharingPickerStartDidFailWithError(_ error:Error){
        DispatchQueue.main.async{[weak self] in
            guard let self=self,self.busy,self.awaitingPicker,self.stream==nil else{return}
            self.stop(message:self.describe(error),origin:"Sélecteur iOS")
        }
    }
    func setBackground(_ background:Bool){
        inBackground=background
        // Capture belongs to this controller, not to the visible SwiftUI tab.
        // Never stop it merely because the app is no longer frontmost.
        if busy,background,stream != nil {
            UserDefaults.standard.set("Recopie en cours lors du passage en arrière-plan.",forKey:"mirrorLastDiagnostic")
        }else if !background, !busy {
            lastDiagnostic=UserDefaults.standard.string(forKey:"mirrorLastDiagnostic") ?? ""
        }
    }
    private func describe(_ error:Error)->String{
        let ns=error as NSError
        return "\(ns.localizedDescription) [\(ns.domain), \(ns.code)]"
    }
    private func selectVideoMode(_ capabilities:ReceiverCapabilities)->Bool{
        let requestedEdge=longEdge,requestedFPS=fps
        let frameRates=requestedFPS==60 ? [60,30]:[30]
        var selected:(Int,Int)?
        // Retain a selected 4K definition at 30 fps before falling back to HD.
        for edge in [3840,1920,1280] where edge<=requestedEdge{
            for rate in frameRates where capabilities.supports(longEdge:edge,fps:rate){selected=(edge,rate);break}
            if selected != nil{break}
        }
        guard let (edge,rate)=selected,capabilities.maxWidth>=16,capabilities.maxHeight>=16 else{
            stop(message:"Cette TV n’annonce aucun mode vidéo compatible. Essaie de rouvrir le récepteur TCL Mirror.");return false
        }
        receiverCapabilities=capabilities;longEdge=edge;fps=rate
        if edge != requestedEdge || rate != requestedFPS{
            let label=edge==3840 ? "4K":(edge==1920 ? "1080p":"720p")
            fallbackDescription="Mode adapté aux capacités de la TV : \(label), \(rate) images/s cibles."
        }
        return true
    }
    private func start(_ filter:SCContentFilter){
        guard busy,stream==nil,let transport=transport,let capabilities=receiverCapabilities else{return}
        let token=generation
        // contentRect is expressed in points; pointPixelScale provides the
        // selected source's pixel density on iOS 27. Never invent 4K detail by
        // enlarging a smaller screen capture.
        let rect=filter.contentRect,pointScale=Double(filter.pointPixelScale)
        let sourceWidth=Double(rect.width)*pointScale,sourceHeight=Double(rect.height)*pointScale
        guard pointScale.isFinite,pointScale>0,sourceWidth.isFinite,sourceHeight.isFinite,sourceWidth>=16,sourceHeight>=16 else{
            stop(message:"iOS n’a pas fourni de dimensions de capture valides.");return
        }
        let highProfile=longEdge==3840,targetFPS=fps
        var scale=min(1.0,Double(longEdge)/max(sourceWidth,sourceHeight))
        // A TV's AVC decoder may accept 3840x2160 without accepting a
        // 2160x3840 portrait stream. Respect the authenticated receiver limits
        // on both axes instead of rotating the maximum dimensions implicitly.
        let maxWidth=min(3840,capabilities.maxWidth),maxHeight=min(2160,capabilities.maxHeight)
        scale=min(scale,min(Double(maxWidth)/sourceWidth,Double(maxHeight)/sourceHeight))
        guard sourceWidth*scale>=16,sourceHeight*scale>=16 else{stop(message:"La zone choisie est trop étroite pour la recopie vidéo.");return}
        let config=SCStreamConfiguration()
        config.width=max(16,Int(sourceWidth*scale)/2*2);config.height=max(16,Int(sourceHeight*scale)/2*2)
        // Keep the frame limiter used by the verified iOS build. Setting an
        // encoder's expected frame rate cannot make iOS deliver more frames.
        // Audio samples continue through their independent branch below.
        config.capturesAudio=captureAudio;config.sampleRate=48000;config.channelCount=2
        let bitrate=videoBitrate(width:config.width,height:config.height)
        let output=CapturePipeline(fps:targetFPS,bitrate:bitrate,highProfile:highProfile,transport:transport,format:{[weak self] width,height in
            DispatchQueue.main.async{
                guard let self=self,self.generation==token,self.busy else{return}
                let description="\(width) × \(height) · \(targetFPS) images/s cibles"
                self.videoDescription=description;self.status=(self.fallbackDescription.map{$0+" "} ?? "")+"Écran entier partagé · "+description+(self.audioWarning ? " · audio en récupération" : "")
            }
        },fail:{[weak self] message in DispatchQueue.main.async{guard let self=self,self.generation==token else{return};self.stop(message:message,origin:"Encodage vidéo")}},audioHealth:{[weak self] warning in
            DispatchQueue.main.async{
                guard let self=self,self.generation==token,self.busy else{return}
                self.audioWarning=warning
                if let description=self.videoDescription {
                    self.status=(self.fallbackDescription.map{$0+" "} ?? "")+"Écran entier partagé · "+description+(warning ? " · audio en récupération" : "")
                }
            }
        })
        pipeline=output
        let stream=SCStream(filter:filter,configuration:config,delegate:self);self.stream=stream
        do{
            try stream.addStreamOutput(output,type:.screen,sampleHandlerQueue:output.queue)
            if captureAudio{try stream.addStreamOutput(output,type:.audio,sampleHandlerQueue:output.queue)}
        }catch{stop(message:describe(error),origin:"Configuration capture");return}
        Task { @MainActor in
            do{
                try await stream.startCapture();guard self.generation==token else{try? await stream.stopCapture();return}
                self.didStartCapture=true
                if self.videoDescription==nil{self.status=(self.fallbackDescription.map{$0+" "} ?? "")+"Partage autorisé · attente de la première image…"}
                DispatchQueue.main.asyncAfter(deadline:.now()+12){[weak self] in
                    guard let self=self,self.generation==token,self.busy,self.didStartCapture,self.videoDescription==nil else{return}
                    // A silent capture may be protected content or a system
                    // transition; don't falsely report a disconnect or stop it.
                    self.status="Le partage est autorisé, mais aucune image n’est encore encodée. Affiche l’accueil de l’iPhone et vérifie que le récepteur est ouvert."
                }
            }
            catch{if self.generation==token{self.stop(message:"Démarrage de la recopie impossible : "+self.describe(error)+(highProfile ? " Essaie 1080p à 30 images/s.":""),origin:"Démarrage capture")}}
        }
    }
    private func videoBitrate(width:Int,height:Int)->Int{
        if longEdge==1280{return fps==60 ? 6_000_000:4_000_000}
        if longEdge==1920{return fps==60 ? 12_000_000:8_000_000}
        // 4K caps are 20 Mb/s at 30 fps and 32 Mb/s at 60 fps. A smaller
        // native source uses less bandwidth, without reducing the HD budget.
        let hdBudget=fps==60 ? 12_000_000:8_000_000
        let scaled=Int(Double(hdBudget)*Double(width*height)/Double(1920*1080))
        return min(fps==60 ? 32_000_000:20_000_000,max(hdBudget,scaled))
    }
    func stream(_ stream:SCStream,didStopWithError error:Error){DispatchQueue.main.async{[weak self] in guard let self=self,self.stream===stream else{return};self.stop(message:self.describe(error),origin:"Arrêt système SCStream")}}
    func stop(message:String="Partage arrêté.",origin:String="Recopie"){
        if busy {
            let phase=inBackground ? "arrière-plan" : "premier plan"
            let stage=didStartCapture ? "capture démarrée" : "capture non démarrée"
            lastDiagnostic="\(origin) · \(phase) · \(stage) : \(message)"
            UserDefaults.standard.set(lastDiagnostic,forKey:"mirrorLastDiagnostic")
        }
        generation=UUID();busy=false;status=message;awaitingPicker=false;didStartCapture=false;audioWarning=false;videoDescription=nil;receiverCapabilities=nil;fallbackDescription=nil;let previous=stream;stream=nil;let oldPipeline=pipeline;pipeline=nil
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
    private var audio=AudioEncoder()
    private let audioHealth:(Bool)->Void
    private var audioFailures=0
    private let transport:Transport
    private let fps:Int
    private let fail:(String)->Void
    private var lastVideo = -Double.infinity
    private var closed=false
    init(fps:Int,bitrate:Int,highProfile:Bool,transport:Transport,format:@escaping(Int,Int)->Void,fail:@escaping(String)->Void,audioHealth:@escaping(Bool)->Void){
        self.fps=fps;self.transport=transport;self.fail=fail;self.audioHealth=audioHealth
        video=VideoEncoder(fps:fps,bitrate:bitrate,highProfile:highProfile,send:{type,pts,data in transport.send(type:type,pts:pts,payload:data)},format:format,fail:fail)
        super.init()
    }
    func stream(_ stream:SCStream,didOutputSampleBuffer sample:CMSampleBuffer,of type:SCStreamOutputType){
        guard !closed,CMSampleBufferIsValid(sample),CMSampleBufferDataIsReady(sample)else{return}
        if type == .screen {
            let pts=CMTimeGetSeconds(CMSampleBufferGetPresentationTimeStamp(sample))
            guard pts.isFinite,pts>=0 else{return}
            if pts<lastVideo{
                // ScreenCaptureKit may reset its timeline during a transition.
                // Recreate the encoder/config rather than enqueueing backwards
                // timestamps into the same compression session.
                video.close();lastVideo = -Double.infinity
            }
            guard pts-lastVideo>=0.95/Double(fps),transport.canAcceptRawVideoFrame()else{return}
            lastVideo=pts;video.encode(sample)
        }else if type == .audio {
            do{
                let bytes=try audio.encode(sample);let pts=CMTimeGetSeconds(CMSampleBufferGetPresentationTimeStamp(sample))
                if !bytes.isEmpty,pts.isFinite,pts>=0{
                    transport.send(type:4,pts:UInt64(pts*1_000_000),payload:bytes)
                    if audioFailures>=3{audioHealth(false)}
                    audioFailures=0
                }
            }catch{
                // Apps can change audio formats during foreground transitions.
                // Drop only the unusable audio sample; reset and retry on the
                // next sample instead of ending the encrypted video session.
                audio=AudioEncoder()
                if audioFailures<3{
                    audioFailures+=1
                    if audioFailures==3{audioHealth(true)}
                }
            }
        }
    }
    func close(){queue.async{self.closed=true;self.video.close()}}
}
