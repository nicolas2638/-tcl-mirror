import AVFoundation

final class AudioEncoder {
    private var converter:AVAudioConverter?
    private var inputFormat:AVAudioFormat?
    private let destination=AVAudioFormat(commonFormat:.pcmFormatInt16,sampleRate:48000,channels:2,interleaved:true)!
    func encode(_ sample:CMSampleBuffer)throws->Data {
        guard let description=CMSampleBufferGetFormatDescription(sample),let format=AVAudioFormat(formatDescription:description) else{return Data()}
        let count=CMSampleBufferGetNumSamples(sample)
        guard count>0,let input=AVAudioPCMBuffer(pcmFormat:format,frameCapacity:AVAudioFrameCount(count))else{return Data()}
        input.frameLength=AVAudioFrameCount(count)
        guard CMSampleBufferCopyPCMDataIntoAudioBufferList(sample,at:0,frameCount:Int32(count),into:input.mutableAudioBufferList)==noErr else{throw NSError(domain:"Audio capture",code:1)}
        if inputFormat != format{converter=AVAudioConverter(from:format,to:destination);inputFormat=format}
        guard let converter=converter,let output=AVAudioPCMBuffer(pcmFormat:destination,frameCapacity:AVAudioFrameCount(Double(count)*48000/format.sampleRate+256))else{throw NSError(domain:"Audio conversion",code:2)}
        var supplied=false;var error:NSError?
        let status=converter.convert(to:output,error:&error){_,outStatus in
            if supplied{outStatus.pointee = .noDataNow;return nil};supplied=true;outStatus.pointee = .haveData;return input
        }
        if let error=error{throw error};if status == .error{throw NSError(domain:"Audio conversion",code:3)}
        let buffer=output.audioBufferList.pointee.mBuffers
        guard let data=buffer.mData,output.frameLength>0 else{return Data()}
        return Data(bytes:data,count:Int(output.frameLength)*4)
    }
}
