import type {
  ApplyButtonMessage,
  ApplyCompleteMessage,
  ExtensionToApp,
  JobPageMessage,
} from './protocol';
import type { CompletionSignal } from './postingWatch';
import { POSTING_QUERY_KEYS, sanitizeUrl } from './sanitize';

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
  // 이름 우선순위(rec_idx → gno → gi_no)대로 찾는다. 이름은 대소문자를 가리지 않는다
  const params = [...url.searchParams];
  for (const name of POSTING_QUERY_KEYS) {
    const value = params.find(([key]) => key.toLowerCase() === name)?.[1];
    if (value) return value;
  }
  return /\/(?:GI_Read|wd)\/(\d+)/.exec(url.pathname)?.[1] ?? null;
}

/** 사이트(호스트)와 공고 번호. 사이트가 다르면 번호가 같아도 다른 공고다 */
function knownKey(url: string): string | null {
  const key = postingKey(url);
  if (!key) return null;
  try {
    return `${new URL(url).hostname}#${key}`;
  } catch {
    return null;
  }
}

/** 회사를 읽은 공고만 */
const withCompany = (page: JobPageMessage | undefined) =>
  page?.companies.length ? page : undefined;

/** 같은 사이트(호스트)인가 */
function sameHost(a: string, b: string): boolean {
  try {
    return new URL(a).hostname === new URL(b).hostname;
  } catch {
    return false;
  }
}

/** 주소의 경로 (뒤 `/` 없이). 주소가 아니면 null */
function pathOf(url: string): string | null {
  try {
    return new URL(url).pathname.replace(/\/+$/, '');
  } catch {
    return null;
  }
}

/** 번호로 찾을 수 있게 기억하는 공고 수 (오래된 것부터 잊는다) */
const MAX_KNOWN_POSTINGS = 200;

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

/** 공고 탭에서 연 새 탭의 출처. `path`: 그 탭의 첫 공고 아닌 페이지 경로 — 지원 흐름은 그 아래로만 이어진다 */
type OpenedFrom = { page: JobPageMessage; path?: string };

/** service worker가 다시 시작돼도 이어 쓰도록 `storage.session`에 두는 모양 */
export type TabPagesState = {
  pages: [number, JobPageMessage][];
  active: number | null;
  /** 이전 버전이 저장한 탭별 마지막 공고. 되살릴 때 번호별 공고로 옮긴다 */
  lastPostings?: [number, JobPageMessage][];
  knownPostings?: [string, JobPageMessage][];
  openedFrom?: [number, OpenedFrom][];
  completed?: string[];
  externalUrls?: [number, string][];
  documentUrls?: [number, string][];
};

export class TabPages {
  private pages = new Map<number, JobPageMessage>();
  private active: number | null = null;
  /**
   * 공고 번호 → 공고. 지원 완료 화면 주소의 공고 번호로 어느 공고에 지원했는지 찾는다.
   * 탭을 닫아도 남긴다 — 번호가 같을 때만 쓰므로 다른 회사로 붙지 않는다
   */
  private knownPostings = new Map<string, JobPageMessage>();
  /**
   * 공고 탭에서 연 새 탭(잡코리아 즉시 지원 등) → 연 순간 그 공고. 새 탭이 공고 페이지가 아닌 동안 카드에 그 공고를 보인다.
   * 새 탭이 자기 공고를 보이거나 닫히면 지운다
   */
  private openedFrom = new Map<number, OpenedFrom>();
  /** 자동 기록으로 보낸 공고 주소. 프레임이 여럿이거나 완료 화면을 다시 열어도 한 공고는 한 번만 자동 기록한다 */
  private completed = new Set<string>();
  /** 동기화 중인 외부 사이트 탭의 전체 주소. 외부 공고 주소는 쿼리를 일부 지우므로 이동 판단은 원래 주소로 한다 */
  private externalUrls = new Map<number, string>();
  /**
   * 공고를 읽은 탭의 실제 문서 주소. 사람인 스크롤은 공고 번호를 구역 번호로 바꿔 보내므로,
   * 탭 주소와 비교할 때는 이 주소를 쓴다 (`#seq`만 바뀔 때 카드를 비우지 않게)
   */
  private documentUrls = new Map<number, string>();

  /** 탭의 공고가 바뀜. 보고 있는 탭이면 앱에 보낼 메시지 */
  posting(
    tabId: number,
    page: JobPageMessage,
    externalUrl?: string,
    documentUrl?: string,
  ): ExtensionToApp | null {
    if (documentUrl) this.documentUrls.set(tabId, documentUrl);
    else this.documentUrls.delete(tabId);
    if (externalUrl) this.externalUrls.set(tabId, externalUrl);
    else this.externalUrls.delete(tabId);
    this.pages.set(tabId, page);
    this.openedFrom.delete(tabId);
    this.remember(page);
    return tabId === this.active ? page : null;
  }

  private remember(page: JobPageMessage) {
    const key = knownKey(page.url);
    if (!key || page.companies.length === 0) return;
    // 원문은 빼고 둔다 (완료 기록에는 쓰지 않고, 저장 용량을 넘기지 않게)
    const light: JobPageMessage = { ...page };
    delete light.postingText;
    this.knownPostings.delete(key);
    this.knownPostings.set(key, light);
    const oldest = this.knownPostings.keys().next().value;
    if (this.knownPostings.size > MAX_KNOWN_POSTINGS && oldest !== undefined)
      this.knownPostings.delete(oldest);
  }

  /** 새 탭이 열림. 공고 탭에서 열었으면(지정 사이트) 그 순간의 공고를 둔다. 바뀐 게 있으면 true */
  created(tabId: number, openerTabId: number | undefined): boolean {
    if (openerTabId === undefined || this.externalUrls.has(openerTabId)) return false;
    const page = withCompany(this.pages.get(openerTabId));
    if (page) this.openedFrom.set(tabId, { page });
    return !!page;
  }

  /**
   * 탭이 공고가 아닌 페이지로 옮김 (`url`: 그 페이지 주소, `site`: 그 주소의 설정 사이트 id).
   * 공고 탭에서 연 탭이 같은 사이트의 지원 흐름(첫 페이지 경로 아래)에 있으면 연 공고를 카드에 보인다.
   * 그 흐름을 벗어나면 연 공고를 잊는다 — 관계없는 페이지에 그 회사 카드가 따라붙지 않게
   */
  left(tabId: number, url?: string, site?: string): ExtensionToApp | null {
    this.externalUrls.delete(tabId);
    const shown = url ? this.applyFlowPosting(tabId, url, site) : undefined;
    if (shown) {
      this.pages.set(tabId, shown);
      return tabId === this.active ? shown : null;
    }
    this.documentUrls.delete(tabId);
    const had = this.pages.delete(tabId);
    return tabId === this.active && had ? { type: 'pageLeft' } : null;
  }

  private applyFlowPosting(tabId: number, url: string, site?: string) {
    const from = this.openedFrom.get(tabId);
    if (!from) return undefined;
    const sameSite = site !== undefined ? site === from.page.site : sameHost(from.page.url, url);
    const path = pathOf(url);
    if (!sameSite || path === null || (from.path !== undefined && !path.startsWith(from.path))) {
      this.openedFrom.delete(tabId);
      return undefined;
    }
    from.path ??= path;
    return from.page;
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
    if (url && this.sameDocumentAsShown(tabId, url)) return null;
    // 지원 흐름 안에서 다음 화면으로(OnPass → OnPassResult): 카드를 지웠다 다시 띄우지 않는다
    if (url && this.pages.has(tabId) && this.inApplyFlow(tabId, url)) return null;
    return this.left(tabId);
  }

  /** 지금 카드의 공고와 같은 문서인가 (공고 주소 또는 읽은 탭의 문서 주소 기준) */
  private sameDocumentAsShown(tabId: number, url: string): boolean {
    const page = this.pages.get(tabId);
    if (!page) return false;
    const documentUrl = this.documentUrls.get(tabId);
    return sameDocument(page.url, url) || (!!documentUrl && sameDocument(documentUrl, url));
  }

  private inApplyFlow(tabId: number, url: string): boolean {
    const from = this.openedFrom.get(tabId);
    const path = pathOf(url);
    return (
      !!from?.path &&
      path !== null &&
      path.startsWith(from.path) &&
      sameHost(from.page.url, url) &&
      this.pages.get(tabId) === from.page
    );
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
      knownPostings: [...this.knownPostings],
      openedFrom: [...this.openedFrom],
      completed: [...this.completed],
      externalUrls: [...this.externalUrls],
      documentUrls: [...this.documentUrls],
    };
  }

  /** 저장해 둔 상태로 되살린다 (service worker 재시작) */
  static restore(state: TabPagesState | undefined): TabPages {
    const tabs = new TabPages();
    if (!state) return tabs;
    tabs.pages = new Map(state.pages);
    tabs.active = state.active;
    if (state.knownPostings) tabs.knownPostings = new Map(state.knownPostings);
    // 이전 버전이 저장한 상태에는 없다. 그때는 탭별 마지막 공고 · 지금 열린 공고로 시작한다
    else for (const [, page] of state.lastPostings ?? state.pages) tabs.remember(page);
    tabs.openedFrom = new Map(state.openedFrom);
    tabs.completed = new Set(state.completed);
    tabs.externalUrls = new Map(state.externalUrls);
    tabs.documentUrls = new Map(state.documentUrls);
    return tabs;
  }

  /**
   * 지원 완료 화면 감지 (HIS-017). **완료 화면 주소의 공고 번호로 공고를 찾는다.**
   * 번호로 찾은 공고만 `verified`다 — 앱은 그때만 자동으로 기록하고 나머지는 사람이 확인한다.
   * 완료 화면이 새 탭에 떠도(잡코리아 즉시 지원) 번호가 같으면 찾는다. 공고 탭을 닫았어도 같다.
   * 번호가 있는데 모르는 공고면(추천 목록 등) 회사를 채우지 않는다.
   * 번호가 없으면 지금 그 탭 카드의 공고만 채운다. 사람이 확인 폼에서 고칠 수 있다.
   */
  complete(tabId: number, signal: CompletionSignal) {
    const frameKey = postingKey(signal.frameUrl);
    // 외부 사이트는 문구로만 찾아 믿을 수 없다. 공고 번호가 같아 보여도 자동 기록하지 않는다
    const external = this.externalUrls.has(tabId);
    const matched = external || frameKey === null ? undefined : this.postingFor(frameKey, signal);
    if (matched) {
      if (this.completed.has(matched.url)) return null;
      this.completed.add(matched.url);
    }
    const shown =
      external || frameKey === null
        ? (withCompany(signal.page ?? undefined) ?? withCompany(this.pages.get(tabId)))
        : undefined;
    return completionMessage(signal, !!matched, matched ?? shown);
  }

  /** 번호가 같은 공고: 지금 화면에서 읽은 공고가 그 번호면 그것, 아니면 기억한 공고 */
  private postingFor(key: string, signal: CompletionSignal) {
    const read = withCompany(signal.page ?? undefined);
    if (read && postingKey(read.url) === key) return read;
    const known = knownKey(signal.frameUrl);
    return known ? this.knownPostings.get(known) : undefined;
  }

  /** 탭을 닫음 */
  closed(tabId: number): ExtensionToApp | null {
    this.openedFrom.delete(tabId);
    return this.left(tabId);
  }
}
