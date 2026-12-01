/**
 * 한 페이지에 공고가 여럿 붙는 사이트: 사람인은 공고 아래로 스크롤하면 다음 공고를 이어 붙인다.
 * 주소의 `rec_idx`는 처음 연 공고 그대로이고, 지금 공고는 해시 `#seq=N`으로만 바뀐다.
 * 공고마다 `section.jview.jview-{순번}-{공고 번호}` 구역이 있다 (2026-12-01 실측: 주소 rec_idx와 첫 구역 번호가 달랐고,
 * `og:title`은 어느 구역의 회사도 아니었다. 떠 있는 머리 `.jview_floating`은 `#seq` 공고의 회사였다)
 */
const SECTION_SELECTOR = 'section.jview';
/** 공고가 이어 붙는 페이지 주소 (사람인 공고 상세). 이 주소에서만 구역으로 읽는다 */
const RELAY_PATH = /^\/zf_user\/jobs\/relay\/view$/;
const SECTION_CLASS = /^jview-(\d+)-(\d+)$/;
const TITLE_SELECTOR = '.jv_header .tit_job';

export type PostingSection = {
  element: Element;
  /** 사람인이 붙인 순번 (`#seq`) */
  seq: string;
  /** 이 구역 공고의 번호 (`rec_idx`) */
  postingNumber: string;
};

export function postingSections(doc: Document): PostingSection[] {
  return [...doc.querySelectorAll(SECTION_SELECTOR)].flatMap((element) => {
    for (const name of element.classList) {
      const match = SECTION_CLASS.exec(name);
      if (match?.[1] && match[2]) return [{ element, seq: match[1], postingNumber: match[2] }];
    }
    return [];
  });
}

/** 주소의 `#seq=N` */
export function seqOf(url: string): string | null {
  try {
    return /(?:^#|&)seq=(\d+)/.exec(new URL(url).hash)?.[1] ?? null;
  } catch {
    return null;
  }
}

export function isRelayPage(url: string): boolean {
  try {
    return RELAY_PATH.test(new URL(url).pathname);
  } catch {
    return false;
  }
}

/**
 * 지금 공고 구역. 이어 붙는 페이지가 아니면 `none`(문서 전체를 읽는다).
 * `#seq`가 있는데 그 구역이 아직 붙지 않았으면 `waiting` — 첫 구역으로 잘못 읽지 않고 기다린다.
 * `#seq`가 없으면 첫 구역
 */
export type SectionLookup =
  { kind: 'none' } | { kind: 'waiting' } | { kind: 'section'; section: PostingSection };

export function currentSection(doc: Document, url: string): SectionLookup {
  if (!isRelayPage(url)) return { kind: 'none' };
  const sections = postingSections(doc);
  const seq = seqOf(url);
  const found = seq === null ? sections[0] : sections.find((section) => section.seq === seq);
  return found ? { kind: 'section', section: found } : { kind: 'waiting' };
}

/** 공고 번호가 같은 구역 (지원 완료 화면의 번호로 어느 공고에 지원했는지 찾는다) */
export function sectionWithNumber(doc: Document, postingNumber: string): PostingSection | null {
  return postingSections(doc).find((section) => section.postingNumber === postingNumber) ?? null;
}

export function sectionTitle(section: PostingSection): string | null {
  return section.element.querySelector(TITLE_SELECTOR)?.textContent ?? null;
}

/** 주소의 공고 번호를 그 구역의 번호로 바꾼다 (공고 주소 · 번호 대조가 지금 공고를 가리키게) */
export function withPostingNumber(url: string, postingNumber: string): string {
  const parsed = new URL(url);
  parsed.searchParams.set('rec_idx', postingNumber);
  return parsed.toString();
}
