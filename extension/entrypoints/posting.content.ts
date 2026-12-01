import {
  applyButtonCovering,
  completeOnPage,
  completionSignal,
  RESCAN,
  isReadyToReport,
  readPage,
  WAIT_FOR_COMPANY_MS,
  type PageReport,
} from '@/lib/postingWatch';
import { DEFAULT_CONFIG, configProblems, hostPatterns, type SiteConfig } from '@/lib/siteConfig';
import { sameDocument } from '@/lib/tabPages';
import { seqOf } from '@/lib/postingSections';
import { showLaunchDialog } from '@/lib/launchDialog';
import { ASK_LAUNCH } from '@/lib/launchPrompt';
import type { ContentScriptContext } from 'wxt/utils/content-script-context';

async function currentConfig(): Promise<SiteConfig> {
  const stored = (await browser.storage.local.get('siteConfig')).siteConfig;
  return configProblems(stored).length === 0 ? (stored as SiteConfig) : DEFAULT_CONFIG;
}

/** 확장을 새로고침하면 열려 있던 탭의 이 스크립트는 끊긴다. 끊긴 뒤 보내면 그 자리에서 예외가 나므로 보내지 않는다 */
const report = (message: PageReport) => {
  if (!browser.runtime?.id) return;
  void browser.runtime.sendMessage(message).catch(() => undefined);
};

/** 맨 바깥 페이지. 다른 사이트 프레임에서는 읽을 수 없다 */
function topPage() {
  try {
    return { doc: window.top!.document, url: window.top!.location.href };
  } catch {
    return null;
  }
}

/**
 * 공고 페이지면 회사명 · 공고 원문을 읽어 background에 보낸다.
 * 회사명이 아직 없으면(본문을 나중에 불러오는 사이트) DOM 변화를 보며 최대 5초 기다린다. 폴링하지 않는다.
 */
/** 진행 중인 읽기의 감시. 새 읽기가 시작되면 끊는다 (스크롤로 순번이 빠르게 바뀌어도 하나만 돈다) */
let pendingScan: { observer: MutationObserver; timer: number } | null = null;

function stopPendingScan() {
  if (!pendingScan) return;
  pendingScan.observer.disconnect();
  clearTimeout(pendingScan.timer);
  pendingScan = null;
}

/**
 * `url`: 읽을 주소. 주소 변경 이벤트는 주소가 바뀌기 직전에 오므로 그 이벤트의 새 주소를 넘긴다 (실측: 한 순번씩 늦게 읽음).
 * 회사를 아직 못 읽었으면 DOM 변화를 보며 최대 5초 기다린다. 폴링하지 않는다
 */
function scan(config: SiteConfig, ctx: ContentScriptContext, url?: string) {
  stopPendingScan();
  const at = url ?? location.href;
  const read = () => readPage(document, at, config);
  const first = read();
  if (isReadyToReport(first, document, at)) {
    report(first);
    return;
  }
  const observer = new MutationObserver(() => {
    const next = read();
    if (!isReadyToReport(next, document, at)) return;
    stopPendingScan();
    report(next);
  });
  observer.observe(document.documentElement, { childList: true, subtree: true });
  // 끝내 구역이 붙지 않으면(구조가 바뀐 경우) 예전처럼 문서 전체를 읽어 보낸다
  const timer = ctx.setTimeout(() => {
    stopPendingScan();
    const last = read();
    report(
      isReadyToReport(last, document, at) ? last : readPage(document, at, config, { kind: 'none' }),
    );
  }, WAIT_FOR_COMPANY_MS);
  pendingScan = { observer, timer };
}

/** 스크롤 · 크기 변화 때 지원 버튼이 카드 자리를 가리는지 알린다 (바뀔 때만) */
function watchApplyButton(config: SiteConfig, ctx: ContentScriptContext) {
  let last: boolean | null = null;
  const check = () => {
    const covering = applyButtonCovering(document, location.href, config, {
      width: window.innerWidth,
      height: window.innerHeight,
    });
    if (covering !== last) report({ kind: 'applyButton', covering });
    last = covering;
  };
  ctx.addEventListener(window, 'scroll', check, { passive: true });
  ctx.addEventListener(window, 'resize', check);
  check();
}

/** 지원 완료 화면(HIS-017)을 DOM 변화마다 0.5초 모아 확인하고, 주소마다 한 번만 알린다 */
function watchCompletion(config: SiteConfig, ctx: ContentScriptContext) {
  let reported: string | null = null;
  let pending = false;
  const check = () => {
    pending = false;
    if (reported === location.href || !completeOnPage(document, location.href, config)) return;
    reported = location.href;
    report(completionSignal(location.href, topPage(), config));
  };
  const observer = new MutationObserver(() => {
    if (pending) return;
    pending = true;
    ctx.setTimeout(check, 500);
  });
  observer.observe(document.documentElement, {
    childList: true,
    subtree: true,
    characterData: true,
  });
  ctx.onInvalidated(() => observer.disconnect());
  check();
}

export default defineContentScript({
  // 런타임 등록: background가 설정 도메인 중 권한이 있는 곳에만 등록한다 (WEB-002 · WEB-014)
  registration: 'runtime',
  matches: hostPatterns(DEFAULT_CONFIG),
  runAt: 'document_idle',
  async main(ctx) {
    const config = await currentConfig();
    // iframe 안(사람인 입사지원 레이어 등)에서는 지원 완료 화면만 본다. 공고 · 지원 버튼은 맨 바깥 페이지 기준
    if (window !== window.top) {
      watchCompletion(config, ctx);
      return;
    }
    scan(config, ctx);
    watchApplyButton(config, ctx);
    watchCompletion(config, ctx);
    // "지원 이력 확인" 버튼: 다시 읽고 응답한다 (응답이 없으면 background가 이 스크립트를 다시 넣는다)
    // 앱이 꺼져 있을 때 앱 실행 확인창 (background가 띄울지 정한다)
    browser.runtime.onMessage.addListener((message: unknown, _sender, sendResponse) => {
      if (ctx.isInvalid) return undefined;
      // 고른 답은 sendResponse로 돌려준다. Promise를 돌려주면 Chrome 버전에 따라 답이 비어 온다 (Chromium 131 실측)
      if (message === ASK_LAUNCH) {
        void showLaunchDialog(document).then(sendResponse);
        return true;
      }
      if (message !== RESCAN) return undefined;
      scan(config, ctx);
      return Promise.resolve(true);
    });
    // SPA 주소 변경(원티드 등): 이전 회사 결과를 비우고 다시 읽는다 (WEB-015)
    ctx.addEventListener(window, 'wxt:locationchange', ({ newUrl, oldUrl }) => {
      if (sameDocument(newUrl.href, oldUrl.href)) {
        // 같은 문서 안 다음 공고(사람인 스크롤 `#seq=1` → `#seq=2`): 비우지 않고 지금 공고로 다시 읽는다.
        // 처음 붙는 `#seq=0` 등 순번이 그대로면 같은 공고
        if (seqOf(newUrl.href) !== seqOf(oldUrl.href)) scan(config, ctx, newUrl.href);
        return;
      }
      report({ kind: 'left' });
      scan(config, ctx, newUrl.href);
    });
  },
});
