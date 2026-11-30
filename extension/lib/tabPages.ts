import type {
  ApplyButtonMessage,
  ApplyCompleteMessage,
  ExtensionToApp,
  JobPageMessage,
} from './protocol';
import type { CompletionSignal } from './postingWatch';
import { sanitizeUrl } from './sanitize';

/**
 * 탭마다 마지막 공고 상태를 기억하고, **보고 있는 탭**의 상태만 앱에 보낸다 (WEB-015).
 * 다른 탭으로 옮기면 그 탭의 공고를 보내거나, 공고가 아니면 pageLeft를 보낸다.
 */
/**
 * 같은 공고 주소인가: 공고 정보와 같은 규칙(허용 쿼리만 · 해시 없음)으로 거른 주소가 같으면.
 * 저장한 공고 주소는 이미 걸러져 있어 탭 주소(`view_type=…#seq=0`)와 그대로 비교하면 늘 다르다 (실측)
 */
export function sameDocument(a: string, b: string): boolean {
  try {
    return sanitizeUrl(a) === sanitizeUrl(b);
  } catch {
    return false;
  }
}

/**
 * 주소의 공고 번호 (사람인 `rec_idx` · 잡코리아 `GI_Read/번호` 또는 `GI_No` · 원티드 `wd/번호` 등). 없으면 null.
 * 지원 완료 화면이 어느 공고의 것인지 대조하는 데 쓴다
 */
export function postingKey(raw: string): string | null {
  let url: URL;
  try {
    url = new URL(raw);
  } catch {
    return null;
  }
  for (const key of ['rec_idx', 'gno', 'GI_No']) {
    const value = url.searchParams.get(key);
    if (value) return value;
  }
  return /\/(?:GI_Read|wd)\/(\d+)/.exec(url.pathname)?.[1] ?? null;
}

/** 지금 화면에 떠 있고 회사를 읽은 공고 */
const shownPosting = (signal: CompletionSignal) =>
  signal.page?.companies.length ? signal.page : undefined;

/** 해시만 다르면 같은 페이지 */
export function sameExternalPage(a: string, b: string): boolean {
  return a.split('#')[0] === b.split('#')[0];
}

/** `posting`이 없으면(어느 공고인지 모르거나 다른 공고) 회사를 채우지 않고 완료 화면 주소를 싣는다 */
function completionMessage(
  signal: CompletionSignal,
  verified: boolean,
  posting: JobPageMessage | undefined,
): ApplyCompleteMessage {
  const { site, url, companies, title } = posting ?? {
    site: signal.site,
    url: signal.frameUrl,
    companies: [],
    title: undefined,
  };
  return {
    type: 'applyComplete',
    site,
    url,
    companies,
    ...(title ? { title } : {}),
    verified,
  };
}

/** service worker가 다시 시작돼도 이어 쓰도록 `storage.session`에 두는 모양 */
export type TabPagesState = {
  pages: [number, JobPageMessage][];
  active: number | null;
  lastPostings?: [number, JobPageMessage][];
  completed?: string[];
  externalUrls?: [number, string][];
};

export class TabPages {
  private pages = new Map<number, JobPageMessage>();
  private active: number | null = null;
  /** 탭마다 마지막으로 본 공고. 완료 화면이 공고 주소가 아니어도(공고를 떠나도) 그 탭의 공고로 기록하도록 탭을 닫을 때까지 둔다 */
  private lastPostings = new Map<number, JobPageMessage>();
  /** 자동 기록으로 보낸 공고 주소. 프레임이 여럿이거나 완료 화면을 다시 열어도 한 공고는 한 번만 자동 기록한다 */
  private completed = new Set<string>();
  /** 동기화 중인 외부 사이트 탭의 전체 주소. 외부 공고 주소는 쿼리를 일부 지우므로 이동 판단은 원래 주소로 한다 */
  private externalUrls = new Map<number, string>();

  /** 탭의 공고가 바뀜. 보고 있는 탭이면 앱에 보낼 메시지 */
  posting(tabId: number, page: JobPageMessage, externalUrl?: string): ExtensionToApp | null {
    if (externalUrl) this.externalUrls.set(tabId, externalUrl);
    else this.externalUrls.delete(tabId);
    this.pages.set(tabId, page);
    this.lastPostings.set(tabId, page);
    return tabId === this.active ? page : null;
  }

  /** 탭이 공고가 아닌 페이지로 옮김 */
  left(tabId: number): ExtensionToApp | null {
    this.externalUrls.delete(tabId);
    const had = this.pages.delete(tabId);
    return tabId === this.active && had ? { type: 'pageLeft' } : null;
  }

  applyButton(tabId: number, covering: boolean): ApplyButtonMessage | null {
    return tabId === this.active ? { type: 'applyButton', covering } : null;
  }

  /** 다른 탭을 보기 시작함 */
  activate(tabId: number): ExtensionToApp {
    this.active = tabId;
    return this.pages.get(tabId) ?? { type: 'pageLeft' };
  }

  /** 보고 있는 탭의 지금 상태 (다시 연결했을 때 보냄) */
  current(): ExtensionToApp {
    return (this.active !== null && this.pages.get(this.active)) || { type: 'pageLeft' };
  }

  /**
   * 탭이 새 페이지를 불러오기 시작함 (다른 사이트로 가도 알 수 있도록). 새 페이지가 공고면 콘텐츠 스크립트가 다시 알린다.
   * 주소가 해시만 다르면 같은 문서라 공고를 지우지 않는다 (사람인은 공고를 연 뒤 `#seq=0`을 붙인다)
   */
  navigating(tabId: number, url?: string): ExtensionToApp | null {
    const external = this.externalUrls.get(tabId);
    if (external !== undefined)
      return url && sameExternalPage(external, url) ? null : this.left(tabId);
    const page = this.pages.get(tabId);
    if (page && url && sameDocument(page.url, url)) return null;
    return this.left(tabId);
  }

  /** 외부 사이트 동기화 중인 탭인가 */
  isExternal(tabId: number): boolean {
    return this.externalUrls.has(tabId);
  }

  /** 이 탭의 공고를 알고 있는가 */
  has(tabId: number): boolean {
    return this.pages.has(tabId);
  }

  /** 저장할 상태 */
  state(): TabPagesState {
    return {
      pages: [...this.pages],
      active: this.active,
      lastPostings: [...this.lastPostings],
      completed: [...this.completed],
      externalUrls: [...this.externalUrls],
    };
  }

  /** 저장해 둔 상태로 되살린다 (service worker 재시작) */
  static restore(state: TabPagesState | undefined): TabPages {
    const tabs = new TabPages();
    if (!state) return tabs;
    tabs.pages = new Map(state.pages);
    tabs.active = state.active;
    // 이전 버전이 저장한 상태에는 없다. 그때는 지금 열려 있는 공고로 시작한다
    tabs.lastPostings = new Map(state.lastPostings ?? state.pages);
    tabs.completed = new Set(state.completed);
    tabs.externalUrls = new Map(state.externalUrls);
    return tabs;
  }

  /**
   * 지원 완료 화면 감지 (HIS-017). 회사는 그 순간 화면에서 읽은 공고 → 그 탭의 공고 → 그 탭을 연 탭의 공고 순으로 찾는다.
   * 완료 화면 주소의 공고 번호가 그 공고와 같을 때만 `verified`다. 앱은 그때만 자동으로 기록하고 나머지는 사람이 확인한다.
   * 번호가 다르면 다른 공고에 지원한 것이므로(추천 목록 등) 회사를 채우지 않는다.
   * 번호가 없으면 지금 화면에 떠 있는 공고만 채운다. 사람이 확인 폼에서 고칠 수 있다.
   */
  complete(tabId: number, openerTabId: number | undefined, signal: CompletionSignal) {
    const source = this.completionSource(tabId, openerTabId, signal);
    const frameKey = postingKey(signal.frameUrl);
    // 외부 사이트는 문구로만 찾아 믿을 수 없다. 공고 번호가 같아 보여도 자동 기록하지 않는다
    const external = this.externalUrls.has(tabId);
    const verified =
      !external && !!source && frameKey !== null && frameKey === postingKey(source.url);
    if (verified) {
      if (this.completed.has(source.url)) return null;
      this.completed.add(source.url);
    }
    // 번호로 확인되지 않으면 기억해 둔 공고로 채우지 않는다. 지금 화면에 떠 있는 공고만 확인 폼에 미리 넣는다
    const shown = external || frameKey === null ? shownPosting(signal) : undefined;
    return completionMessage(signal, verified, verified ? source : shown);
  }

  private completionSource(
    tabId: number,
    openerTabId: number | undefined,
    signal: CompletionSignal,
  ) {
    if (signal.page && signal.page.companies.length > 0) return signal.page;
    const own = this.lastPostings.get(tabId);
    if (own) return own;
    return openerTabId === undefined ? undefined : this.lastPostings.get(openerTabId);
  }

  /** 탭을 닫음 */
  closed(tabId: number): ExtensionToApp | null {
    this.lastPostings.delete(tabId);
    return this.left(tabId);
  }
}
