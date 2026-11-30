// @vitest-environment happy-dom
import { describe, expect, it } from 'vitest';
import { isCompletePage, visibleText } from '@/lib/completion';
import { completeOnPage, completionSignal } from '@/lib/postingWatch';
import { DEFAULT_CONFIG, domainSite, type SiteConfig } from '@/lib/siteConfig';

const parse = (html: string) => new DOMParser().parseFromString(html, 'text/html');
const wanted = DEFAULT_CONFIG.sites.find((site) => site.id === 'wanted')!;

describe('지원 완료 화면 감지 (HIS-017)', () => {
  it('보이는 글자에 완료 문구가 있으면 완료 화면 (줄바꿈 · 띄어쓰기 달라도)', () => {
    const doc = parse('<body><div role="dialog"><h2>지원이\n  완료 되었습니다</h2></div></body>');
    expect(isCompletePage(doc, 'https://www.wanted.co.kr/wd/300001', wanted)).toBe(true);
  });

  it('script · style 안의 문구(번들 번역 문구 등)는 보지 않는다', () => {
    const doc = parse(
      '<body><h1>프론트엔드 개발자</h1><script>const t = "지원이 완료되었습니다"</script>' +
        '<style>/* 지원이 완료되었습니다 */</style></body>',
    );
    expect(visibleText(doc)).toBe('프론트엔드개발자');
    expect(isCompletePage(doc, 'https://www.wanted.co.kr/wd/300001', wanted)).toBe(false);
  });

  it('사람인 입사지원 레이어의 "입사지원 완료!" 화면을 완료로 본다, 공고의 "입사지원" 버튼만으로는 아니다', () => {
    const saramin = DEFAULT_CONFIG.sites.find((site) => site.id === 'saramin')!;
    const url = 'https://www.saramin.co.kr/zf_user/member/apply/complete?rec_idx=1';
    const done = parse(
      '<body><h2>입사지원 완료!</h2><p>방금 지원한 공고는 <a>지원현황</a>에서 확인 가능합니다.</p></body>',
    );
    expect(isCompletePage(done, url, saramin)).toBe(true);
    const posting = parse('<body><h1>웹 퍼블리셔 채용</h1><button>입사지원</button></body>');
    expect(
      isCompletePage(posting, 'https://www.saramin.co.kr/zf_user/jobs/view?rec_idx=1', saramin),
    ).toBe(false);
  });

  it('공고 화면의 "지원하기" · "지원 완료" 배지만으로는 완료로 보지 않는다', () => {
    const doc = parse('<body><button>지원하기</button><span>지원 완료</span></body>');
    expect(isCompletePage(doc, 'https://www.wanted.co.kr/wd/300001', wanted)).toBe(false);
  });
});

describe('지원 완료 화면 감지 — 주소 · 도메인 · 설정 (HIS-017)', () => {
  it('주소가 completePatterns에 맞으면 문구 없이도 완료 화면', () => {
    const site = { ...wanted, completePatterns: ['^/apply/complete'], completeTexts: [] };
    expect(
      isCompletePage(parse('<body></body>'), 'https://www.wanted.co.kr/apply/complete?id=1', site),
    ).toBe(true);
    expect(isCompletePage(parse('<body></body>'), 'https://www.wanted.co.kr/wd/1', site)).toBe(
      false,
    );
  });

  it('완료 화면은 공고 주소가 아니어도(지원 팝업 등) 설정 도메인이면 본다, 다른 도메인 · http는 보지 않는다', () => {
    const done = parse('<body><p>입사지원이 완료되었습니다.</p></body>');
    expect(domainSite('https://www.saramin.co.kr/zf_user/apply/popup', DEFAULT_CONFIG)?.id).toBe(
      'saramin',
    );
    expect(
      completeOnPage(done, 'https://www.saramin.co.kr/zf_user/apply/popup', DEFAULT_CONFIG),
    ).toBe(true);
    expect(completeOnPage(done, 'https://example.com/done', DEFAULT_CONFIG)).toBe(false);
    expect(completeOnPage(done, 'http://www.saramin.co.kr/done', DEFAULT_CONFIG)).toBe(false);
  });

  it('설정의 completePatterns 정규식 오류는 경로와 함께 알린다', async () => {
    const { configProblems } = await import('@/lib/siteConfig');
    const config: SiteConfig = {
      version: 1,
      sites: [{ ...wanted, completePatterns: ['('] }],
    };
    expect(configProblems(config)).toEqual(['sites[0].completePatterns[0]: 정규식이 아닙니다']);
    expect(
      configProblems({ version: 1, sites: [{ ...wanted, completeTexts: undefined }] }),
    ).toEqual(['sites[0]: 항목 모양이 다릅니다']);
  });
});

describe('지원 완료 기록은 완료 화면을 본 순간의 공고를 싣는다', () => {
  const posting = parse(
    '<head><meta property="og:title" content="[가상전자(주)] 프론트엔드"></head><body><a class="company">가상전자(주)</a></body>',
  );
  const frame = 'https://www.saramin.co.kr/zf_user/member/apply/complete?rec_idx=1&token=비밀';
  const top = 'https://www.saramin.co.kr/zf_user/jobs/view?rec_idx=1';

  it('맨 바깥이 공고면 그 공고를, 완료 화면 주소는 허용한 쿼리만 남겨 싣는다', () => {
    const signal = completionSignal(frame, { doc: posting, url: top }, DEFAULT_CONFIG);
    expect(signal.site).toBe('saramin');
    expect(signal.page?.url).toBe(top);
    expect(signal.frameUrl).toBe(
      'https://www.saramin.co.kr/zf_user/member/apply/complete?rec_idx=1',
    );
  });

  it('맨 바깥을 읽을 수 없거나 공고가 아니면 공고 없이 보낸다', () => {
    expect(completionSignal(frame, null, DEFAULT_CONFIG).page).toBeNull();
    const list = { doc: parse('<body></body>'), url: 'https://www.saramin.co.kr/zf_user/search' };
    expect(completionSignal(frame, list, DEFAULT_CONFIG).page).toBeNull();
  });
});
