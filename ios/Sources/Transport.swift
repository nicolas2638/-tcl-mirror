import Foundation
import Network
import CryptoKit

extension Data {
    mutating func u32(_ value: UInt32) { var v=value.bigEndian; Swift.withUnsafeBytes(of: &v) { append(contentsOf:$0) } }
    mutating func u64(_ value: UInt64) { var v=value.bigEndian; Swift.withUnsafeBytes(of: &v) { append(contentsOf:$0) } }
}

/// A bounded encrypted TCP stream. All mutable state belongs to `queue`.
final class Transport {
    let queue=DispatchQueue(label:"mirror.transport",qos:.userInteractive)
    private var connection: NWConnection?
    private var key: SymmetricKey?
    private var challenge=Data()
    private var sequence: UInt64=0
    private var pending=0
    private var ready=false
    private var generation=UUID()
    private var heartbeat: DispatchSourceTimer?
    var onReady:(()->Void)?
    var onError:((String)->Void)?

    func connect(endpoint:NWEndpoint,code:String) {
        let hex=code.filter{!$0.isWhitespace}.lowercased()
        guard hex.count==32,hex.allSatisfy({$0.isHexDigit}) else { onError?("Le code TV doit contenir 32 caractères hexadécimaux.");return }
        let chars=Array(hex);var bytes=Data()
        for i in stride(from:0,to:32,by:2){guard let value=UInt8(String(chars[i...i+1]),radix:16)else{return};bytes.append(value)}
        queue.async { [self] in
            self.closeInternal();let token=self.generation
            self.key=SymmetricKey(data:bytes);self.sequence=0;self.pending=0
            let tcp=NWProtocolTCP.Options();tcp.noDelay=true
            let conn=NWConnection(to:endpoint,using:NWParameters(tls:nil,tcp:tcp));self.connection=conn
            conn.stateUpdateHandler={ [weak self] state in
                guard let self=self,self.generation==token else{return}
                switch state {
                case .ready: self.readExact(16){ data in self.challenge=data;self.sendInternal(type:1,pts:0,payload:data);self.readAck() }
                case .failed(let error): self.fail(error.localizedDescription)
                default:break
                }
            }
            conn.start(queue:self.queue)
            self.queue.asyncAfter(deadline:.now()+10){[weak self] in guard let self=self,self.generation==token,!self.ready else{return};self.fail("La TV ne répond pas ou le code d’association est incorrect.")}
        }
    }
    private func readExact(_ count:Int,done:@escaping(Data)->Void){
        let token=generation
        connection?.receive(minimumIncompleteLength:count,maximumLength:count){[weak self] data,_,_,error in
            guard let self=self,self.generation==token else{return}
            guard error==nil,let data=data,data.count==count else{self.fail("Connexion interrompue.");return};done(data)
        }
    }
    private func readAck(){readExact(4){ [self] header in
        let n=header.reduce(0){($0<<8)|Int($1)}
        guard n==61 else{self.fail("Réponse TV invalide.");return}
        self.readExact(n){ [self] box in
            do {
                guard let key=self.key else{return}
                let plain=try AES.GCM.open(AES.GCM.SealedBox(combined:box),using:key,authenticating:Data("TCLM1-TV".utf8)+self.challenge)
                var expected=Data();expected.u64(0);expected.append(1);expected.u64(0);expected.append(self.challenge)
                guard plain==expected else{throw NSError(domain:"Pairing",code:1)}
                self.ready=true;self.onReady?()
                let timer=DispatchSource.makeTimerSource(queue:self.queue)
                timer.schedule(deadline:.now()+3,repeating:3);timer.setEventHandler{[weak self] in self?.sendInternal(type:5,pts:0,payload:Data())};timer.resume();self.heartbeat=timer
                let token=self.generation
                self.connection?.receive(minimumIncompleteLength:1,maximumLength:1){[weak self] _,_,_,_ in guard let self=self,self.generation==token else{return};self.fail("La télévision a fermé la session.")}
            }catch{self.fail("Code TV incorrect ou session non authentifiée.")}
        }
    }}
    func send(type:UInt8,pts:UInt64,payload:Data){queue.async{if self.ready{self.sendInternal(type:type,pts:pts,payload:payload)}}}
    private func sendInternal(type:UInt8,pts:UInt64,payload:Data){
        guard let conn=connection,let key=key else{return}
        do{
            var plain=Data();plain.u64(sequence);sequence+=1;plain.append(type);plain.u64(pts);plain.append(payload)
            let sealed=try AES.GCM.seal(plain,using:key,authenticating:Data("TCLM1-iOS".utf8)+challenge)
            guard let box=sealed.combined,box.count<=4*1024*1024 else{fail("Image trop grande.");return}
            var packet=Data();packet.u32(UInt32(box.count));packet.append(box)
            guard pending+packet.count<=2*1024*1024 else{fail("Réseau saturé. Essaie le profil 720p.");return}
            pending+=packet.count;let token=generation;let size=packet.count
            conn.send(content:packet,completion:.contentProcessed{[weak self] error in
                guard let self=self,self.generation==token else{return};self.pending-=size
                if let error=error{self.fail(error.localizedDescription)}
            })
        }catch{fail(error.localizedDescription)}
    }
    private func fail(_ message:String){closeInternal();onError?(message)}
    private func closeInternal(){generation=UUID();ready=false;heartbeat?.cancel();heartbeat=nil;connection?.cancel();connection=nil;key=nil;pending=0}
    func close(){queue.async{self.closeInternal()}}
}
