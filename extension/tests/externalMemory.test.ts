import { describe, expect, it } from 'vitest';
import { grantedExternalOrigins, originPattern, pageKey, remember } from '@/lib/externalMemory';
import { DEFAULT_CONFIG, hostPatterns } from '@/lib/siteConfig';

describe('외부 사이트 기억 (사이트별 허용, 2026-12-13)', () => {
  it('동기화한 공고 주소는 해시를 빼고 한 번만, 최근 것을 끝에 둔다', () => {
    const list = remember(
      remember([], 'https://a.example.com/jobs/1#top'),
      'https://a.example.com/jobs/2',
    );
    expect(remember(list, 'https://a.example.com/jobs/1')).toEqual([
      'https://a.example.com/jobs/2',
      'https://a.example.com/jobs/1',
    ]);
    expect(pageKey('https://a.example.com/jobs/1?id=3#x')).toBe(
      'https://a.example.com/jobs/1?id=3',
    );
  });

  it('300개를 넘으면 오래된 주소부터 잊는다', () => {
    let list: string[] = [];
    for (let index = 0; index < 305; index += 1)
      list = remember(list, `https://a.example.com/${index}`);
    expect(list).toHaveLength(300);
    expect(list[0]).toBe('https://a.example.com/5');
  });

  it('사이트 권한 패턴은 https 사이트 하나만', () => {
    expect(originPattern('https://careers.example.com/jobs/1?id=2')).toBe(
      'https://careers.example.com/*',
    );
    expect(originPattern('http://careers.example.com/')).toBeNull();
    expect(originPattern('not a url')).toBeNull();
  });

  it('허용 목록에서 지정 사이트 · 전체 패턴을 빼고 사용자가 허용한 외부 사이트만', () => {
    const granted = [
      'https://*.saramin.co.kr/*',
      'https://*/*',
      'https://careers.example.com/*',
      'http://old.example.com/*',
    ];
    expect(grantedExternalOrigins(granted, DEFAULT_CONFIG)).toEqual([
      'https://careers.example.com/*',
    ]);
  });
});

describe('외부 사이트 기억: 지정 사이트와 구분', () => {
  it('기본 지정 사이트 권한은 설정에서 빠져도 외부 사이트로 보지 않는다 (리뷰)', () => {
    const config = {
      ...DEFAULT_CONFIG,
      sites: DEFAULT_CONFIG.sites.filter((site) => site.id !== 'wanted'),
    };
    expect(
      grantedExternalOrigins(['https://*.wanted.co.kr/*'], config, hostPatterns(DEFAULT_CONFIG)),
    ).toEqual([]);
  });
});
