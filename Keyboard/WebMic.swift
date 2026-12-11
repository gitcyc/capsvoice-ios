import WebKit

// 实验：在键盘里用 WKWebView 的 getUserMedia 录音（WebKit 在独立进程录音）
// 网页把 16kHz float32 的 base64 分包回传，原生直接转发给 CapsWriter。
final class WebMic: NSObject, WKScriptMessageHandler, WKUIDelegate, WKNavigationDelegate {
    let web: WKWebView
    var onLog: ((String) -> Void)?
    var onChunk: ((String) -> Void)?   // base64 float32 16k mono
    var onReady: (() -> Void)?
    var onLevel: ((Double) -> Void)?
    private var loaded = false

    override init() {
        let cfg = WKWebViewConfiguration()
        cfg.allowsInlineMediaPlayback = true
        cfg.mediaTypesRequiringUserActionForPlayback = []
        web = WKWebView(frame: CGRect(x: 0, y: 0, width: 2, height: 2), configuration: cfg)
        super.init()
        cfg.userContentController.add(self, name: "mic")
        web.uiDelegate = self
        web.navigationDelegate = self
        web.alpha = 0.02
        web.loadHTMLString(WebMic.html, baseURL: URL(string: "https://localhost/"))
    }

    func webView(_ w: WKWebView, didFinish n: WKNavigation!) { loaded = true; onLog?("网页已加载"); onReady?() }

    func webView(_ w: WKWebView, requestMediaCapturePermissionFor origin: WKSecurityOrigin,
                 initiatedByFrame frame: WKFrameInfo, type: WKMediaCaptureType,
                 decisionHandler: @escaping (WKPermissionDecision) -> Void) {
        onLog?("网页请求麦克风，已同意")
        decisionHandler(.grant)
    }

    func start() { web.evaluateJavaScript("startMic(); null") { _, e in if let e { self.onLog?("JS 出错: \(e.localizedDescription)") } } }
    func stop(_ done: @escaping () -> Void) {
        web.evaluateJavaScript("stopMic(); null") { _, _ in done() }
    }

    func userContentController(_ c: WKUserContentController, didReceive m: WKScriptMessage) {
        guard let d = m.body as? [String: Any] else { return }
        if let l = d["log"] as? String { onLog?(l) }
        if let p = d["pcm"] as? String { onChunk?(p) }
        if let v = d["lvl"] as? Double { onLevel?(v) }
    }

    static let html = """
    <!doctype html><html><body><script>
    let ctx=null, stream=null, node=null, src=null, n=0;
    function post(o){ window.webkit.messageHandlers.mic.postMessage(o); }
    function b64(f32){ const u=new Uint8Array(f32.buffer); let s=''; for(let i=0;i<u.length;i+=0x8000){ s+=String.fromCharCode.apply(null,u.subarray(i,i+0x8000)); } return btoa(s); }
    function down(buf, from){ if(from===16000) return buf; const r=from/16000, len=Math.floor(buf.length/r), out=new Float32Array(len);
      for(let i=0;i<len;i++){ const a=Math.floor(i*r), b=Math.min(buf.length, Math.floor((i+1)*r)); let s=0; for(let j=a;j<b;j++) s+=buf[j]; out[i]=s/Math.max(1,b-a);} return out; }
    let want=false;
    function cleanup(){ try{ if(node){node.disconnect();} if(src){src.disconnect();} if(stream){stream.getTracks().forEach(t=>t.stop());} if(ctx){ctx.close();} }catch(e){} node=src=stream=ctx=null; }
    async function startMic(){
      want=true;
      try{
        n=0;
        const st = await navigator.mediaDevices.getUserMedia({audio:{echoCancellation:false,noiseSuppression:false,autoGainControl:true,channelCount:1}});
        if(!want){ st.getTracks().forEach(t=>t.stop()); post({log:'麦克风打开前已松手，立即关闭'}); return; }
        stream = st;
        ctx = new (window.AudioContext||window.webkitAudioContext)();
        await ctx.resume();
        if(!want){ cleanup(); post({log:'麦克风打开前已松手，立即关闭'}); return; }
        post({log:'麦克风已打开, 采样率 '+ctx.sampleRate});
        src = ctx.createMediaStreamSource(stream);
        node = ctx.createScriptProcessor(4096,1,1);
        node.onaudioprocess = e => { if(!want) return; const raw=e.inputBuffer.getChannelData(0); let q=0; for(let i=0;i<raw.length;i+=4){q+=raw[i]*raw[i];} const lvl=Math.sqrt(q/(raw.length/4)); const d=down(raw, ctx.sampleRate); n+=d.length; post({pcm:b64(new Float32Array(d)), lvl:lvl}); };
        src.connect(node); node.connect(ctx.destination);
      }catch(e){ post({log:'getUserMedia 失败: '+e.name+' '+e.message}); }
    }
    async function stopMic(){
      want=false;
      const had = !!stream;
      cleanup();
      post({log: had ? '麦克风已关闭, 共 '+(n/16000).toFixed(1)+' 秒' : '麦克风已关闭（还没打开）'});
    }
    </script></body></html>
    """
}
