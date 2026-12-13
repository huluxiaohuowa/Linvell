import Foundation
import WebKit

struct DocumentScrollAnchor {
    let line: Double
    let progress: Double
}

final class PreviewScrollBridge: NSObject, WKScriptMessageHandler {
    weak var preview: MarkdownPreview?
    func userContentController(_ userContentController: WKUserContentController,didReceive message: WKScriptMessage) {
        guard message.frameInfo.isMainFrame else { return }
        if message.name == "linvellEdit" { preview?.edit(message.body) }
        else { preview?.receivedScroll(message.body) }
    }
}

enum PreviewScrollScript {
    static let source = #"""
    (() => {
      let requestedY = null, cache = null;
      const main = document.querySelector('main[data-source-lines]');
      if (!main) return;
      const total = () => Math.max(1, Number(main.dataset.sourceLines));
      // Layout is stable during scrolling. Rebuild only after reflow.
      const invalidate = () => { cache = null; };
      new ResizeObserver(invalidate).observe(main);
      window.addEventListener('resize',invalidate);
      main.addEventListener('load',invalidate,true);
      document.fonts?.addEventListener('loadingdone',invalidate);
      const points = () => cache ??= Array.from(main.children)
        .filter(e => e.hasAttribute('data-source-line'))
        .map(e => ({line:Number(e.dataset.sourceLine), y:e.getBoundingClientRect().top+window.scrollY}))
        .filter(p => Number.isFinite(p.line) && Number.isFinite(p.y));
      const preceding = (all,key,value) => {
        let lo = 0, hi = all.length;
        while (lo+1 < hi) {
          const mid = (lo+hi) >>> 1;
          if (all[mid][key] <= value) lo = mid;
          else hi = mid;
        }
        return lo;
      };
      const maximum = () => Math.max(0,document.documentElement.scrollHeight-window.innerHeight);
      window.__linvellSourceScroll = (line,progress) => {
        let y = 0, all = points();
        if (progress >= .999) y = maximum();
        else if (progress > .001 && all.length) {
          const i = preceding(all,'line',line);
          const a = all[i], b = all[i+1] || {line:total()+1,y:document.documentElement.scrollHeight};
          y = a.y+(b.y-a.y)*Math.max(0,Math.min(1,(line-a.line)/Math.max(1,b.line-a.line)));
        }
        window.scrollTo(0,Math.max(0,Math.min(maximum(),y)));
        requestedY = window.scrollY;
      };
      window.addEventListener('scroll',() => {
        const y = window.scrollY;
        // Suppress only our own echo. A real gesture can reverse immediately.
        if (requestedY === y) return;
        requestedY = null;
        const all = points(),max = maximum();
        let line = 1;
        if (all.length) {
          const i = preceding(all,'y',y);
          const a=all[i],b=all[i+1] || {line:total()+1,y:document.documentElement.scrollHeight};
          line=a.line+(b.line-a.line)*Math.max(0,Math.min(1,(y-a.y)/Math.max(1,b.y-a.y)));
        }
        window.webkit.messageHandlers.linvellScroll.postMessage({line,progress:max > 0 ? Math.max(0,Math.min(1,y/max)) : 0});
      },{passive:true});
    })();
    """#
}
