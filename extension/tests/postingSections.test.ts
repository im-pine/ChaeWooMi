// @vitest-environment happy-dom
import { describe, expect, it } from 'vitest';
import { completionSignal, isReadyToReport, readPage } from '@/lib/postingWatch';
import { currentSection, seqOf, withPostingNumber } from '@/lib/postingSections';
import { DEFAULT_CONFIG } from '@/lib/siteConfig';

const parse = (html: string) => new DOMParser().parseFromString(html, 'text/html');
const section = (seq: number, id: number, company: string) => `
  <section class="jview jview-${seq}-${id}">
    <div class="wrap_jv_cont"><div class="wrap_jv_header"><div class="jv_header">
      <div class="title_inner"><a class="company">${company}</a></div>
      <h1 class="tit_job">${company} 개발자</h1>
    </div></div>
    <div class="jv_cont jv_summary">${company} 업무</div>
    <a href="/zf_user/jobs/relay/view?rec_idx=999">추천 공고</a></div>
  </section>`;
// 실측과 같은 모양: 주소 rec_idx(100)는 어느 구역도 아니고, og:title은 다른 회사, 떠 있는 머리는 맨 앞에 있다
const relay =
  parse(`<head><meta property="og:title" content="[가상추천(주)] 다른 공고"></head><body>
  <div class="jview_floating jview"><div class="inner"><div class="jv_header_float"><div class="jv_header">
    <div class="title_inner"><a class="company">가상물산(주)</a></div></div></div></div></div>
  ${section(1, 201, '가상전자(주)')}${section(2, 202, '가상물산(주)')}${section(3, 203, '가상건설(주)')}</body>`);
const base = 'https://www.saramin.co.kr/zf_user/jobs/relay/view?view_type=list&rec_idx=100';

describe('사람인 스크롤: 한 페이지의 여러 공고 중 지금 공고 (실측 2026-12-01)', () => {
  it('#seq가 가리키는 구역의 회사 · 제목 · 원문 · 공고 번호를 읽는다', () => {
    const read = readPage(relay, `${base}#seq=2`, DEFAULT_CONFIG);
    expect(read).toMatchObject({
      kind: 'posting',
      page: {
        companies: ['가상물산(주)'],
        title: '가상물산(주) 개발자',
        postingText: '가상물산(주) 업무',
        url: 'https://www.saramin.co.kr/zf_user/jobs/relay/view?rec_idx=202',
      },
      documentUrl: `${base}#seq=2`,
    });
  });

  it('페이지 전체 값(og:title · 떠 있는 머리 · 추천 링크)은 회사 후보 · 번호에 섞이지 않는다', () => {
    const read = readPage(relay, `${base}#seq=3`, DEFAULT_CONFIG);
    expect(read.kind === 'posting' && read.page.companies).toEqual(['가상건설(주)']);
    expect(read.kind === 'posting' && read.page.url).toContain('rec_idx=203');
  });

  it('#seq가 없으면 첫 구역, #seq 구역이 아직 붙지 않았으면 첫 구역으로 읽지 않고 기다린다 (리뷰)', () => {
    const first = currentSection(relay, base);
    expect(first.kind === 'section' && first.section.postingNumber).toBe('201');
    expect(currentSection(relay, `${base}#seq=9`)).toEqual({ kind: 'waiting' });
    const waiting = readPage(relay, `${base}#seq=9`, DEFAULT_CONFIG);
    expect(waiting.kind === 'posting' && waiting.page.companies).toEqual([]);
    expect(isReadyToReport(waiting, relay, `${base}#seq=9`)).toBe(false);
  });
});

describe('사람인 스크롤: 구역을 쓰지 않는 경우', () => {
  it('이어 붙는 페이지가 아니면 구역이 있어도 문서 전체를 읽는다 (사람인 전용, 리뷰)', () => {
    const other = 'https://www.saramin.co.kr/zf_user/jobs/view?rec_idx=100';
    expect(currentSection(relay, other)).toEqual({ kind: 'none' });
  });

  it('구역이 끝내 붙지 않으면(5초 뒤) 예전처럼 문서 전체를 읽는다', () => {
    const single = parse(
      '<head><meta property="og:title" content="[가상전자(주)] 개발자"></head><body><div class="jv_header"><div class="title_inner"><a class="company">가상전자(주)</a></div></div></body>',
    );
    expect(currentSection(single, base)).toEqual({ kind: 'waiting' });
    const fallback = readPage(single, base, DEFAULT_CONFIG, { kind: 'none' });
    expect(fallback.kind === 'posting' && fallback.page.companies).toEqual(['가상전자(주)']);
    expect(fallback.kind === 'posting' && fallback.page.url).toContain('rec_idx=100');
  });
});

describe('사람인 스크롤: 지원 완료 · 순번', () => {
  it('지원 완료 화면의 공고 번호와 같은 구역을 읽는다 (지금 공고가 아닌 구역의 지원 버튼을 눌러도)', () => {
    const frame = 'https://www.saramin.co.kr/zf_user/member/apply/complete?rec_idx=203';
    const signal = completionSignal(frame, { doc: relay, url: `${base}#seq=1` }, DEFAULT_CONFIG);
    expect(signal.page?.companies).toEqual(['가상건설(주)']);
    expect(signal.page?.url).toContain('rec_idx=203');
  });

  it('순번 읽기 · 공고 번호 바꾸기', () => {
    expect(seqOf(`${base}#seq=12`)).toBe('12');
    expect(seqOf(base)).toBeNull();
    expect(withPostingNumber(`${base}#seq=2`, '202')).toContain('rec_idx=202');
  });
});

describe('사람인: 공고 구역이 나타나기 전에는 보내지 않는다 (실측: 첫 주소 공고의 og:title로 먼저 보냄)', () => {
  it('구역이 붙기 전(og:title만)에는 회사를 비우고 기다리고, 구역이 붙으면 보낸다', () => {
    const early = parse(
      '<head><meta property="og:title" content="[가상추천(주)] 공고"></head><body></body>',
    );
    const read = readPage(early, base, DEFAULT_CONFIG);
    expect(read.kind === 'posting' && read.page.companies).toEqual([]);
    expect(isReadyToReport(read, early, base)).toBe(false);
    expect(isReadyToReport(readPage(relay, base, DEFAULT_CONFIG), relay, base)).toBe(true);
  });

  it('이어 붙는 페이지가 아니면 회사를 읽는 즉시 보낸다 (다른 사이트 지연 없음, 리뷰)', () => {
    const wanted = 'https://www.wanted.co.kr/wd/1';
    const page = parse(
      '<head><meta property="og:title" content="[가상전자] 개발자"></head><body></body>',
    );
    expect(isReadyToReport(readPage(page, wanted, DEFAULT_CONFIG), page, wanted)).toBe(true);
  });
});
