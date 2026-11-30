// @vitest-environment happy-dom
import { describe, expect, it } from 'vitest';
import { presentPhrases } from '@/lib/completion';
import { allCompleteTexts, readExternalPage } from '@/lib/externalPage';
import { sanitizeExternalUrl } from '@/lib/sanitize';
import { DEFAULT_CONFIG } from '@/lib/siteConfig';

const parse = (html: string) => new DOMParser().parseFromString(html, 'text/html');
const URL_A = 'https://careers.example.com/jobs/1';
const jsonLd = (value: object) =>
  `<script type="application/ld+json">${JSON.stringify(value)}</script>`;
const posting = jsonLd({
  '@type': 'JobPosting',
  hiringOrganization: { name: '가상전자(주)' },
  description: '<p>담당 <b>업무</b></p>',
});

describe('외부 사이트 페이지 읽기', () => {
  it('JSON-LD에서 회사와 설명을 읽고, 사이트는 호스트 이름이다', () => {
    const page = readExternalPage(parse(`<head>${posting}</head><body>본문</body>`), URL_A, '');
    expect(page).toMatchObject({
      site: 'careers.example.com',
      companies: ['가상전자(주)'],
      postingText: '담당 업무',
    });
  });

  it('선택한 글을 가장 먼저 쓴다', () => {
    const page = readExternalPage(parse(`<head>${posting}</head>`), URL_A, ' 선택한\n글 ');
    expect(page.postingText).toBe('선택한 글');
  });

  it('JSON-LD가 없으면 회사는 비우고 main → 본문 순으로 원문을 찾는다', () => {
    const main = readExternalPage(parse('<body><main>주요 업무</main>메뉴</body>'), URL_A, '');
    expect(main).toMatchObject({ companies: [], postingText: '주요 업무' });
    const body = readExternalPage(parse('<body><div>전체 글</div></body>'), URL_A, '');
    expect(body.postingText).toBe('전체 글');
  });

  it('플랫폼 이름일 수 있는 og:site_name은 회사가 되지 않는다', () => {
    const doc = parse('<head><meta property="og:site_name" content="가상플랫폼"></head>');
    expect(readExternalPage(doc, URL_A, '').companies).toEqual([]);
  });

  it('이메일 · 전화번호를 가린다', () => {
    const doc = parse('<body><main>문의 a@example.com 010-1234-5678</main></body>');
    const text = readExternalPage(doc, URL_A, '').postingText;
    expect(text).not.toContain('a@example.com');
    expect(text).not.toContain('010-1234-5678');
  });
});

describe('외부 사이트 주소 거르기', () => {
  it('공고 번호 쿼리는 남기고 로그인 · 추적 · 긴 값 · 해시는 지운다', () => {
    const long = 'a'.repeat(65);
    const url = `https://u:p@careers.example.com/j?id=7&token=x&utm_source=y&v=${long}#top`;
    expect(sanitizeExternalUrl(url)).toBe('https://careers.example.com/j?id=7');
  });
});

describe('지원 완료 문구', () => {
  it('설정의 모든 사이트 문구를 중복 없이 쓴다', () => {
    const texts = allCompleteTexts(DEFAULT_CONFIG);
    expect(texts).toContain('지원이 완료되었습니다');
    expect(new Set(texts).size).toBe(texts.length);
  });

  it('보이는 문구만 찾는다 (기준선 비교에 쓴다)', () => {
    const doc = parse('<body>지원이 완료 되었습니다<script>지원 완료되었습니다</script></body>');
    expect(presentPhrases(doc, ['지원이 완료되었습니다', '지원 완료되었습니다'])).toEqual([
      '지원이 완료되었습니다',
    ]);
  });
});
