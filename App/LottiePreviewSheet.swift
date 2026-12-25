import SwiftUI
import WebKit

/// Plays an uploaded Lottie animation in a sheet before the project is built.
/// JSON animations use lottie-web; dotLottie archives use the dotlottie web
/// player. Both players load from a CDN on demand; offline shows a clear note.
@MainActor
struct LottiePreviewSheet: View {
    let file: LottieAnimationUpload
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appFontScale) private var appFontScale

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: file.isDotLottie ? "shippingbox.fill" : "sparkles.rectangle.stack.fill")
                    .foregroundStyle(.tint)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Lottie preview — \(file.originalFileName)").appFont(.headline, weight: .bold)
                    Text("\(file.resourcePath) · \(ByteCountFormatter.string(fromByteCount: Int64(file.data.count), countStyle: .file))")
                        .appFont(.caption2).foregroundStyle(.secondary)
                }
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            LottieWebPlayer(file: file)
                .frame(minWidth: 520, minHeight: 420)
                .background(Color(nsColor: .windowBackgroundColor), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.primary.opacity(0.12)))
            Text("Playback uses the Lottie web player from the internet when available. The bundled animation file itself is unchanged and still copied into Resources/Lottie for the iOS app.")
                .appFont(.caption2).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(18)
        .frame(width: 620, height: 560)
    }
}

private struct LottieWebPlayer: NSViewRepresentable {
    let file: LottieAnimationUpload

    func makeNSView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.defaultWebpagePreferences.allowsContentJavaScript = true
        let view = WKWebView(frame: .zero, configuration: configuration)
        view.setValue(false, forKey: "drawsBackground")
        view.loadHTMLString(html(), baseURL: nil)
        return view
    }

    func updateNSView(_ nsView: WKWebView, context: Context) {}

    private func html() -> String {
        let title = file.originalFileName.replacingOccurrences(of: "<", with: "&lt;")
        let style = """
        html,body{margin:0;height:100%;background:#11171f;color:#e8eef7;font-family:-apple-system,sans-serif;display:flex;align-items:center;justify-content:center;overflow:hidden}
        #box{width:92%;height:92%;display:flex;align-items:center;justify-content:center}
        .note{font-size:12px;color:#9fb0c3;text-align:center;padding:20px}
        """
        if file.isDotLottie {
            let base64 = file.data.base64EncodedString()
            return """
            <!doctype html><html><head><meta charset="utf-8"><style>\(style)</style>
            <script src="https://unpkg.com/@dotlottie/player-component@2/dist/dotlottie-player.mjs" type="module"></script>
            </head><body><div id="box">
            <dotlottie-player src="data:application/zip;base64,\(base64)" autoplay loop style="width:100%;height:100%"></dotlottie-player>
            </div><div class="note" id="fallback">Loading dotLottie player… \(title)</div>
            <script>setTimeout(function(){var f=document.getElementById('fallback');if(f)f.textContent='If the animation does not appear, the dotLottie web player could not load from the internet.';},3500);</script>
            </body></html>
            """
        }
        let raw = String(decoding: file.data, as: UTF8.self).replacingOccurrences(of: "</", with: "<\\/")
        return """
        <!doctype html><html><head><meta charset="utf-8"><style>\(style)</style>
        <script src="https://cdnjs.cloudflare.com/ajax/libs/lottie-web/5.12.2/lottie.min.js"></script>
        </head><body><div id="box"><div id="anim" style="width:100%;height:100%"></div></div>
        <script>
        try {
          lottie.loadAnimation({container: document.getElementById('anim'), renderer: 'svg', loop: true, autoplay: true, animationData: \(raw)});
        } catch (e) {
          document.getElementById('box').innerHTML = '<div class="note">Could not play this Lottie JSON preview: ' + (e && e.message ? e.message : e) + '</div>';
        }
        </script></body></html>
        """
    }
}
