import { presentPhrases } from '@/lib/completion';
import { EXTERNAL_START } from '@/lib/externalMemory';
import { allCompleteTexts, externalCompletionSignal, readExternalPage } from '@/lib/externalPage';
import { RESCAN, type PageReport } from '@/lib/postingWatch';
import { configProblems, DEFAULT_CONFIG, hostPatterns, type SiteConfig } from '@/lib/siteConfig';
import { sameExternalPage } from '@/lib/tabPages';
import type { ContentScriptContext } from 'wxt/utils/content-script-context';

async function currentConfig(): Promise<SiteConfig> {
  const stored = (await browser.storage.local.get('siteConfig')).siteConfig;
  return configProblems(stored).length === 0 ? (stored as SiteConfig) : DEFAULT_CONFIG;
}

const report = (message: PageReport) => {
  if (!browser.runtime?.id) return;
  void browser.runtime.sendMessage(message).catch(() => undefined);
};

function topPage() {
  try {
    return { doc: window.top!.document, url: window.top!.location.href };
  } catch {
    return null;
  }
}

/** 이 프레임의 지원 완료 지켜보기. 동기화할 때 이미 보이던 문구는 지원 완료가 아니다 (공고 본문 · 안내 글) */
function watchCompletion(phrases: string[], ctx: ContentScriptContext) {
  let baseline = presentPhrases(document, phrases);
  let watching = true;
  let pending = false;
  const check = () => {
    pending = false;
    if (!watching) return;
    if (!presentPhrases(document, phrases).some((phrase) => !baseline.includes(phrase))) return;
    watching = false;
    report(externalCompletionSignal(location.href, topPage()));
  };
  const observer = new MutationObserver(() => {
    if (pending || !watching) return;
    pending = true;
    ctx.setTimeout(check, 500);
  });
  observer.observe(document.documentElement, {
    childList: true,
    subtree: true,
    characterData: true,
  });
  ctx.onInvalidated(() => observer.disconnect());
  return {
    restart() {
      baseline = presentPhrases(document, phrases);
      watching = true;
    },
    stop() {
      watching = false;
    },
  };
}

const send = () =>
  report({
    kind: 'posting',
    page: readExternalPage(document, location.href, window.getSelection()?.toString() ?? ''),
    externalUrl: location.href,
  });

/**
 * 외부 사이트 동기화. 사용자가 팝업의 동기화를 누른 탭에만 들어간다 (WEB-002).
 * 그 페이지에 있는 동안만 지원 완료를 지켜보고, 주소가 바뀌면 멈춘다. 다른 페이지로 따라가지 않는다.
 */
export default defineContentScript({
  registration: 'runtime',
  // 런타임 등록이라 여기 값은 쓰지 않는다. 다른 값을 쓰면 manifest 호스트 권한이 늘어난다
  matches: hostPatterns(DEFAULT_CONFIG),
  async main(ctx) {
    // 팝업에서 누른 탭이거나, "항상 읽기"를 허용한 사이트에서 전에 동기화한 공고 주소일 때만 읽는다
    const allowed = await browser.runtime.sendMessage(EXTERNAL_START).catch(() => false);
    if (allowed !== true) return;
    const watch = watchCompletion(allCompleteTexts(await currentConfig()), ctx);
    if (window !== window.top) return;
    send();
    // 동기화를 다시 누름: 지금 화면을 다시 읽고 지켜보기를 새로 시작한다
    browser.runtime.onMessage.addListener((message: unknown) => {
      if (ctx.isInvalid || message !== RESCAN) return undefined;
      watch.restart();
      send();
      return Promise.resolve(true);
    });
    // SPA 주소 변경: 바로 동기화를 끊는다
    ctx.addEventListener(window, 'wxt:locationchange', ({ newUrl, oldUrl }) => {
      if (sameExternalPage(newUrl.href, oldUrl.href)) return;
      watch.stop();
      report({ kind: 'left' });
    });
  },
});
