/// Scripts Xenon runs in a page for its Reader, for translation and to turn a page dark. They are here, apart
/// from the tab that runs them, so that they can be run against a page in a test.
public enum PageTools {
    /// Installed in WebKit's isolated client world. Leave the library dormant until the page needs it.
    public static func darkPage(engine: String) -> String { #"""
    (apply => {
      const appearance = matchMedia('(prefers-color-scheme: dark)');
      function authorDark() {
        // Ask WebKit for the cascaded root value, including cross-origin styles. Dark Reader
        // forces dark !important and rewrites site rules. Exclude its sheets for this synchronous
        // read only. CSSOM disabled doesn't mutate the DOM or yield a frame to the renderer.
        const injected = [];
        let scheme;
        try {
          if (globalThis.DarkReader?.isEnabled()) {
            for (const sheet of document.styleSheets) {
              if (!sheet.disabled && sheet.ownerNode?.classList.contains('darkreader')) {
                injected.push(sheet);
                sheet.disabled = true;
              }
            }
          }
          scheme = getComputedStyle(document.documentElement).colorScheme;
        } finally {
          for (const sheet of injected) sheet.disabled = false;
        }
        if (scheme === 'normal') {
          scheme = document.querySelector('meta[name="color-scheme" i]')?.content ?? '';
        }
        const tokens = scheme.toLowerCase().split(/\s+/);
        return tokens.includes('dark') && (!tokens.includes('light') || appearance.matches);
      }

      // The choice belongs to the tab. Only the need to recolor belongs to this document.
      const refresh = () => {
        if (setDark.requested) apply(!authorDark());
      };
      const source = node => node?.matches?.('style:not(.darkreader), link[rel~="stylesheet" i], meta[name="color-scheme" i]');
      const changes = new MutationObserver(records => {
        if (records.some(({target, type, attributeName, addedNodes, removedNodes}) => {
          if (type === 'attributes' && target === document.documentElement)
            return !attributeName.startsWith('data-darkreader');
          if (type === 'characterData') return source(target.parentElement);
          if (source(target) || (target.localName === 'meta' && attributeName === 'name') ||
              (target.localName === 'link' && attributeName === 'rel')) return true;
          return [...addedNodes, ...removedNodes].some(source);
        })) refresh();
      });
      const watchScheme = () => document.dispatchEvent(new Event('__xenonWatchScheme'));
      function setDark(requested) {
        if (requested !== setDark.requested) {
          setDark.requested = requested;
          if (requested) {
            changes.observe(document.documentElement, {attributes: true});
            changes.observe(document, {subtree: true, childList: true, characterData: true,
              attributeFilter: ['name', 'content', 'href', 'rel', 'media', 'disabled']});
            appearance.addEventListener('change', refresh);
            document.addEventListener('__xenonSchemeChanged', refresh);
            // WebKit can start either world first. Ask now and again if the page starts later.
            document.addEventListener('__xenonSchemeReady', watchScheme, {once: true});
            watchScheme();
            document.addEventListener('load', loaded, true);
            document.addEventListener('DOMContentLoaded', refresh, {once: true});
          } else {
            changes.disconnect();
            appearance.removeEventListener('change', refresh);
            document.removeEventListener('__xenonSchemeChanged', refresh);
            document.removeEventListener('__xenonSchemeReady', watchScheme);
            document.dispatchEvent(new Event('__xenonUnwatchScheme'));
            document.removeEventListener('load', loaded, true);
            document.removeEventListener('DOMContentLoaded', refresh);
          }
        }
        return apply(requested && !authorDark());
      }
      function loaded(event) {
        if (source(event.target)) refresh();
      }
      return globalThis.__xenonSetDark = setDark;
    })(function transform(enabled) {
      if (!enabled) {
        transform.restoreStyles?.();
        if (globalThis.DarkReader?.isEnabled()) DarkReader.disable();
        return false;
      }
      if (!globalThis.DarkReader) {
        \#(engine)
        DarkReader.setFetchMethod(async url => {
          const request = window === top ? url : {url, id: globalThis.__xenonDarkFrame};
          const css = await webkit.messageHandlers.darkPages.postMessage(request);
          return new Response(css, { headers: { 'Content-Type': 'text/css' } });
        });
      }
      if (!DarkReader.isEnabled()) {
        // WebKit exposes the box from a background shorthand separately from
        // -webkit-background-clip: text. Replaying just the box floods the whole
        // heading. Leave clipping and pictures to the site, but let Dark Reader
        // theme ordinary gradients, including those on buttons and page backgrounds.
        // This CSSOM adapter lives only in the isolated client world.
        const styles = CSSStyleDeclaration.prototype;
        const read = styles.getPropertyValue;
        function themeProperty(name) {
          const value = read.call(this, name);
          if (!value || !this.parentRule) return value;
          if (name === 'background-clip') return '';
          if (name === 'background-image' || name === 'list-style-image') {
            if (value.includes('url(') || this.webkitBackgroundClip === 'text' || this.backgroundClip === 'text') return '';
          }
          return value;
        }
        styles.getPropertyValue = themeProperty;
        transform.restoreStyles = () => {
          if (styles.getPropertyValue === themeProperty) styles.getPropertyValue = read;
          delete transform.restoreStyles;
        };
        try {
          // Not immediateModify: it reports the document as ready from the start, so Dark Reader drops its
          // dark fallback before the site's stylesheets are themed and the page flashes white while they load.
          DarkReader.enable();
        } catch (error) {
          transform.restoreStyles();
          throw error;
        }
      }
      return DarkReader.isEnabled();
    })
    """# }

    // ponytail: the reader swaps the article in for the page's body. A page that redraws its own body undoes
    // it, and a picture a page loads late stays empty; move to a separate reader view if that bites.
    /// Shows the page's article alone, or the page again if the article is showing. Answers whether the
    /// article shows.
    public static let reader = readerScript(speaking: false)
    public static let articleText = readerScript(speaking: true)

    private static func readerScript(speaking: Bool) -> String { #"""
    (() => {
      const speaking = \#(speaking);
      const shown = globalThis.__xenonReader;
      if (speaking && shown) return document.body.innerText;
      if (shown) {
        document.body.replaceWith(shown.body);
        document.adoptedStyleSheets = shown.adopted;
        shown.disabled.forEach(sheet => sheet.disabled = false);
        globalThis.__xenonReader = null;
        scrollTo({left:shown.x,top:shown.y,behavior:'instant'});
        return false;
      }
      const text = element => element.textContent.trim();
      // How much of an element's text is links: high in menus and lists of other stories, low in an article.
      const linked = element => {
        const length = text(element).length;
        if (!length) return 0;
        let links = 0;
        for (const link of element.querySelectorAll('a')) links += text(link).length;
        return links / length;
      };
      const hint = element => (element.getAttribute('class') || '') + ' ' + element.id;
      const likely = /article|body|content|entry|main|page|post|text|blog|story/i;
      const unlikely = new RegExp('(^|[-_ ])(ad|ads|advert\\w*|comments?|editsection|footer|newsletter|outbrain'
        + '|promo\\w*|recirc\\w*|recommended|related|share|sharing|sidebar|social|sponsor\\w*|taboola|widget)'
        + '([-_ ]|$)', 'i');

      // Every block of prose scores for the element that holds it, and less for each of the two above that.
      const scores = new Map();
      const score = (element, points) => {
        if (!element || element === document.documentElement) return;
        if (!scores.has(element)) {
          scores.set(element, unlikely.test(hint(element)) ? -25 : likely.test(hint(element)) ? 25 : 0);
        }
        scores.set(element, scores.get(element) + points);
      };
      for (const block of document.querySelectorAll('p,pre,blockquote,td')) {
        const prose = text(block);
        if (prose.length < 25) continue;
        const points = 1 + prose.split(',').length + Math.min(Math.floor(prose.length / 100), 3);
        let holder = block.parentElement;
        for (const share of [1, 2, 6]) {
          score(holder, points / share);
          holder = holder && holder.parentElement;
        }
      }
      let top = null, most = 0;
      for (const [element, points] of scores) {
        const weighed = points * (1 - linked(element));
        scores.set(element, weighed);
        if (weighed > most) { top = element; most = weighed; }
      }
      if (!top) return false;
      // Where the element above scores more, the article is spread over what that one holds.
      for (let above = top.parentElement, last = most; above && above !== document.body;
        above = above.parentElement) {
        const points = scores.get(above);
        if (points === undefined) continue;
        if (points < last / 3) break;
        if (points > last) { top = above; most = points; break; }
        last = points;
      }

      // An article is its `article` element, or the best block with the blocks beside it that read like it.
      const article = top.closest('article');
      const parts = article ? [article] : Array.from(top.parentElement ? top.parentElement.children : [top])
        .filter(part => part === top || (scores.get(part) || 0) >= most / 5
          || (part.tagName === 'P' && text(part).length > 80 && linked(part) < 0.25));
      const leads = element => element.compareDocumentPosition(parts[0]) & Node.DOCUMENT_POSITION_FOLLOWING;
      const kept = element => parts.some(part => part.contains(element));

      // The headline, the writer and the picture under the headline often sit outside the article's text.
      // A page can hold headings it does not show; the headline is the one its title repeats, or the last.
      const headings = Array.from(document.querySelectorAll('h1'))
        .filter(heading => text(heading) && leads(heading) && heading.offsetHeight > 1);
      const headline = headings.find(heading => document.title.includes(text(heading))) || headings.pop();
      // What is marked as the writer often holds a date and buttons too; the name is the part with neither.
      const writer = Array.from(document.querySelectorAll(
        '[rel~=author],[itemprop~=author],[class*=author i],[class*=byline i]'))
        .find(element => !kept(element) && /^\D{3,60}$/.test(text(element))
          && !element.matches('time,button') && !element.querySelector('time,button,svg,img'));
      const picture = headline && Array.from(document.images).find(image =>
        !kept(image) && leads(image) && image.getBoundingClientRect().width >= 300
          && headline.compareDocumentPosition(image) & Node.DOCUMENT_POSITION_FOLLOWING);

      const page = document.createElement('div');
      if (picture) page.append((picture.closest('figure,picture') || picture).cloneNode(true));
      page.append(...parts.map(part => part.cloneNode(true)));
      // A part a page folds away until it is asked for (`until-found`) is still the article.
      page.querySelectorAll('script,style,noscript,nav,aside,form,iframe,button,input,select,svg,footer'
        + ',[hidden]:not([hidden=until-found])').forEach(element => element.remove());
      // What a site hangs around an article goes: sharing, other stories, comments, adverts. Something that
      // holds a third of the text is the article, whatever its name says.
      const whole = text(page).length;
      for (const element of page.querySelectorAll('*')) {
        if (!page.contains(element)) continue;
        const length = text(element).length;
        if (length > whole / 3) continue;
        const prose = () => Array.from(element.querySelectorAll('p')).some(p => text(p).length > 80 && linked(p) < 0.5);
        const listing = /^(UL|OL|DIV|SECTION|TABLE)$/.test(element.tagName) && length > 0 && linked(element) > 0.5
          && !prose();
        if (listing || unlikely.test(hint(element))) element.remove();
      }
      page.querySelectorAll('*').forEach(element =>
        ['style', 'class', 'id', 'width', 'height', 'hidden'].forEach(name => element.removeAttribute(name)));

      const body = document.createElement('body');
      if (!page.querySelector('h1')) {
        const heading = document.createElement('h1');
        heading.textContent = headline ? text(headline) : document.title;
        body.append(heading);
        if (writer) {
          const byline = document.createElement('p');
          byline.className = 'byline';
          byline.textContent = text(writer);
          body.append(byline);
        }
      }
      body.append(...page.childNodes);
      if (speaking) return Array.from(body.children, part => text(part)).join('\n');
      const x = scrollX, y = scrollY;
      const disabled = Array.from(document.styleSheets).filter(sheet => !sheet.disabled);
      disabled.forEach(sheet => sheet.disabled = true);
      const sheet = new CSSStyleSheet();
      sheet.replaceSync(`html{background:Canvas;color:CanvasText;color-scheme:light dark}
        body{font:19px/1.6 ui-serif,Georgia,serif;max-width:42em;margin:0 auto;padding:24px 22px 140px}
        img,video,figure{max-width:100%;height:auto;margin-inline:0}h1{font-size:1.6em;line-height:1.2}
        .byline{color:GrayText;font-size:.85em}a{color:LinkText}pre{overflow:auto}`);
      globalThis.__xenonReader = { body: document.body, adopted: [...document.adoptedStyleSheets], disabled, x, y };
      document.adoptedStyleSheets = [sheet];
      document.body.replaceWith(body);
      scrollTo(0, 0);
      return true;
    })()
    """# }

    /// Answers the page's next texts to translate, each as a number to hand its translation back under and the
    /// text. It starts with the page as it is and goes on to whatever the page adds; none left answers empty.
    public static let textsToTranslate = #"""
    (globalThis.__xenonTranslation ??= (() => {
      const nodes = new Map(), pending = new Map();
      globalThis.__xenonTextCount ??= 0;
      let stale = true, walker = null;
      function forget(node) {
        pending.delete(nodes.get(node)?.id);
        nodes.delete(node);
        stale = true;
      }
      const watch = new MutationObserver(records => {
        if (records.some(change => change.removedNodes.length)) {
          walker = null;
          for (const node of nodes.keys()) if (!document.body?.contains(node)) forget(node);
        }
        for (const change of records) {
          if (change.type === 'characterData') {
            const node = change.target, state = nodes.get(node);
            if (node.nodeValue !== (state?.applied ?? state?.source)) forget(node);
          } else {
            stale = true;
          }
        }
      });
      watch.observe(document, { childList: true, characterData: true, subtree: true });
      return {
        take(limit) {
          const texts = [];
          for (const [id, node] of pending) {
            const state = nodes.get(node);
            if (!document.body?.contains(node) || node.nodeValue !== state.source) forget(node);
            else texts.push([id, state.source]);
          }
          if (!walker && stale && document.body) {
            stale = false;
            walker = document.createTreeWalker(document.body, NodeFilter.SHOW_TEXT);
          }
          while (walker && texts.length < limit) {
            const node = walker.nextNode(), parent = node && node.parentElement;
            if (!node) { walker = null; break; }
            if (nodes.has(node) || !parent || node.nodeValue.trim().length < 2) continue;
            if (/^(SCRIPT|STYLE|NOSCRIPT|CODE|PRE|TEXTAREA)$/.test(parent.tagName)) continue;
            const id = String(globalThis.__xenonTextCount++);
            nodes.set(node, { id, source: node.nodeValue });
            pending.set(id, node);
            texts.push([id, node.nodeValue]);
          }
          return texts;
        },
        put(answers) {
          for (const [id, text] of answers) {
            const node = pending.get(id);
            if (!node) continue;
            const state = nodes.get(node);
            if (!document.body?.contains(node) || node.nodeValue !== state.source) {
              forget(node);
              continue;
            }
            pending.delete(id);
            state.applied = state.source.match(/^\s*/)[0] + text + state.source.match(/\s*$/)[0];
            node.nodeValue = state.applied;
          }
        },
        stop() {
          watch.disconnect();
          for (const [node, state] of nodes) {
            if (document.body?.contains(node) && node.nodeValue === state.applied) node.nodeValue = state.source;
          }
          globalThis.__xenonTranslation = null;
        }
      };
    })()).take(200)
    """#

    /// Puts translations in the page. `answers` is the numbers `textsToTranslate` gave, each with its translation.
    public static let putTranslations = "globalThis.__xenonTranslation?.put(answers)"

    /// Puts the page's own text back and stops looking for more to translate.
    public static let endTranslation = "globalThis.__xenonTranslation?.stop()"
}
