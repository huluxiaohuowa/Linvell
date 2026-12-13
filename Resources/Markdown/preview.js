(() => {
  const main = document.querySelector('main[data-source-lines]');
  if (!main) return;
  const originals = new WeakMap();
  let editing, revision = 0, serial = 0;
  const signature = el => el.outerHTML.replace(/ data-source-(line|start|length)="[0-9]+"/g,'');
  const remember = el => originals.set(el,signature(el));
  Array.from(main.children).forEach(remember);
  function enhance(block) {
    if (window.renderMathInElement) {
      renderMathInElement(block,{trust:false,throwOnError:false,maxExpand:500,
        delimiters:[{left:'$$',right:'$$',display:true},{left:'$',right:'$',display:false}]});
    }
    if (!window.mermaid) return;
    for (const code of block.querySelectorAll('code.language-mermaid')) {
      const source = code.textContent;
      if (source.length > 50000 || code.dataset.rendered) continue;
      code.dataset.rendered = 'true';
      mermaid.render('linvellChart'+(++serial),source).then(({svg}) => {
        if (!code.isConnected) return;
        const graphic = new DOMParser().parseFromString(svg,'image/svg+xml').documentElement;
        if (graphic.localName !== 'svg') return;
        graphic.querySelectorAll('script,foreignObject,image,a').forEach(n => n.remove());
        code.replaceWith(document.importNode(graphic,true));
        window.dispatchEvent(new Event('resize'));
      }).catch(() => { delete code.dataset.rendered; });
    }
  }
  window.__linvellPatch = (html,version) => {
    if (editing) editing.cancel();
    revision = version;
    if (html) {
      const doc = new DOMParser().parseFromString(html,'text/html');
      const next = doc.querySelector('main[data-source-lines]');
      if (!next) return false;
      const styles = document.querySelector('head style');
      const css = doc.querySelector('head style')?.textContent;
      if (styles && css && styles.textContent !== css) styles.textContent = css;
      main.dataset.sourceLines = next.dataset.sourceLines;
      const pool = new Map();
      for (const el of main.children) {
        const key = originals.get(el);
        if (!pool.has(key)) pool.set(key,[]);
        pool.get(key).push(el);
      }
      let cursor = main.firstElementChild;
      for (const block of Array.from(next.children)) {
        const saved = pool.get(signature(block))?.shift();
        const node = saved || block;
        if (saved) {
          for (const key of ['sourceLine','sourceStart','sourceLength']) {
            if (block.dataset[key]) saved.dataset[key] = block.dataset[key];
          }
        } else remember(node);
        if (node !== cursor) main.insertBefore(node,cursor);
        cursor = node.nextElementSibling;
        if (!saved) enhance(node);
      }
      while (cursor) { const old = cursor; cursor = cursor.nextElementSibling; old.remove(); }
    } else Array.from(main.children).forEach(enhance);
    window.dispatchEvent(new Event('resize'));
    return true;
  };
  main.addEventListener('dblclick',event => {
    const el = event.target.closest('p,h1,h2,h3,h4,h5,h6,td,th,li,strong,em,code');
    const block = el?.closest('[data-source-start]');
    if (!block || el.querySelector('*') || el.closest('.katex,svg,a') || editing) return;
    const before = el.textContent;
    if (!before.trim()) return;
    const start = Number(block.dataset.sourceStart), length = Number(block.dataset.sourceLength);
    const finish = save => {
      if (!editing) return;
      editing = null;
      el.removeEventListener('keydown',key);
      el.removeEventListener('blur',blur);
      el.removeAttribute('contenteditable');
      const after = el.innerText;
      el.textContent = before;
      if (save && before !== after) {
        window.webkit.messageHandlers.linvellEdit.postMessage({start,length,before,after,revision});
      }
    };
    const blur = () => finish(true);
    const key = e => {
      if (e.isComposing) return;
      if (e.key === 'Escape' || (e.key === 'Enter' && !e.shiftKey)) {
        e.preventDefault(); finish(e.key === 'Enter');
      }
    };
    editing = {cancel:() => finish(false)};
    el.contentEditable = 'plaintext-only';
    el.addEventListener('keydown',key); el.addEventListener('blur',blur); el.focus();
  });
})();
