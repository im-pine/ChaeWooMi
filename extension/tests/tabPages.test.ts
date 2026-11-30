import { describe, expect, it } from 'vitest';
import type { JobPageMessage } from '@/lib/protocol';
import { sanitizeJobPage } from '@/lib/sanitize';
import type { CompletionSignal } from '@/lib/postingWatch';
import { postingKey, sameDocument, TabPages } from '@/lib/tabPages';

const page = (company: string): JobPageMessage => ({
  type: 'jobPage',
  site: 'wanted',
  url: `https://www.wanted.co.kr/wd/${company.length}`,
  companies: [company],
});

describe('보고 있는 탭의 공고만 앱에 보낸다 (WEB-015)', () => {
  it('보고 있는 탭의 공고는 보내고, 뒤 탭의 공고는 기억만 한다', () => {
    const tabs = new TabPages();
    tabs.activate(1);
    expect(tabs.posting(1, page('가상전자'))).toEqual(page('가상전자'));
    expect(tabs.posting(2, page('가상물산'))).toBeNull();
  });

  it('다른 탭으로 옮기면 그 탭의 공고를, 공고가 없으면 pageLeft를 보낸다', () => {
    const tabs = new TabPages();
    tabs.activate(1);
    tabs.posting(1, page('가상전자'));
    tabs.posting(2, page('가상물산'));
    expect(tabs.activate(2)).toEqual(page('가상물산'));
    expect(tabs.activate(3)).toEqual({ type: 'pageLeft' });
  });

  it('A 공고에서 B 공고로 옮기면 B만 남고, 공고가 아닌 페이지로 가면 pageLeft (QA-020)', () => {
    const tabs = new TabPages();
    tabs.activate(1);
    tabs.posting(1, page('가상전자'));
    expect(tabs.posting(1, page('가상물산'))).toEqual(page('가상물산'));
    expect(tabs.left(1)).toEqual({ type: 'pageLeft' });
    expect(tabs.current()).toEqual({ type: 'pageLeft' });
  });

  it('보고 있는 공고 탭을 닫으면 pageLeft, 뒤 탭을 닫으면 아무것도 보내지 않는다', () => {
    const tabs = new TabPages();
    tabs.activate(1);
    tabs.posting(1, page('가상전자'));
    tabs.posting(2, page('가상물산'));
    expect(tabs.closed(2)).toBeNull();
    expect(tabs.closed(1)).toEqual({ type: 'pageLeft' });
  });

  it('지원 버튼 알림도 보고 있는 탭 것만 보낸다', () => {
    const tabs = new TabPages();
    tabs.activate(1);
    expect(tabs.applyButton(1, true)).toEqual({ type: 'applyButton', covering: true });
    expect(tabs.applyButton(2, true)).toBeNull();
  });
});

describe('등록 도메인 밖으로 이동', () => {
  it('보고 있는 공고 탭이 새 페이지를 불러오기 시작하면 pageLeft, 공고가 없던 탭은 아무것도 보내지 않는다', () => {
    const tabs = new TabPages();
    tabs.activate(1);
    tabs.posting(1, page('가상전자'));
    expect(tabs.navigating(1)).toEqual({ type: 'pageLeft' });
    expect(tabs.navigating(1)).toBeNull();
    expect(tabs.current()).toEqual({ type: 'pageLeft' });
  });

  it('같은 공고에서 해시가 붙는 loading은 공고를 지우지 않는다 (사람인 #seq=0 실측 버그)', () => {
    const tabs = new TabPages();
    tabs.activate(1);
    // 실제 흐름처럼 콘텐츠 스크립트가 거른 공고 (view_type 등은 지워짐)
    const raw = 'https://www.saramin.co.kr/zf_user/jobs/relay/view?view_type=list&rec_idx=12345678';
    const posting = sanitizeJobPage({
      type: 'jobPage',
      site: 'saramin',
      url: raw,
      companies: ['가상전자(주)'],
    });
    tabs.posting(1, posting);
    expect(tabs.navigating(1, `${raw}#seq=0`)).toBeNull();
    expect(tabs.navigating(1, raw)).toBeNull();
    expect(tabs.current()).toEqual(posting);
    expect(
      tabs.navigating(
        1,
        'https://www.saramin.co.kr/zf_user/jobs/relay/view?view_type=list&rec_idx=99',
      ),
    ).toEqual({ type: 'pageLeft' });
  });

  it('같은 공고 주소 판단: 허용 쿼리 · 경로가 같으면 같고, 공고 번호가 다르면 다르다', () => {
    const base = 'https://www.saramin.co.kr/zf_user/jobs/view?rec_idx=1';
    expect(sameDocument(base, `${base}&view_type=list#seq=0`)).toBe(true);
    expect(sameDocument(base, 'https://www.saramin.co.kr/zf_user/jobs/view?rec_idx=2')).toBe(false);
    expect(sameDocument(base, 'not a url')).toBe(false);
  });
});

describe('service worker 재시작에도 탭별 공고를 잃지 않는다 (백그라운드 탭 실측 버그)', () => {
  it('저장한 상태로 되살리면 이전에 연 뒤 탭으로 옮길 때 그 공고를 보낸다', () => {
    const before = new TabPages();
    before.activate(1);
    before.posting(2, page('가상전자'));
    before.posting(3, page('가상물산'));
    const restored = TabPages.restore(JSON.parse(JSON.stringify(before.state())));
    expect(restored.activate(3)).toEqual(page('가상물산'));
  });

  it('저장한 상태가 없으면 빈 상태', () => {
    expect(TabPages.restore(undefined).current()).toEqual({ type: 'pageLeft' });
  });
});

const posting = (company: string, id: number): JobPageMessage => ({
  type: 'jobPage',
  site: 'saramin',
  url: `https://www.saramin.co.kr/zf_user/jobs/view?rec_idx=${id}`,
  companies: [company],
});

const signal = (frame: string, page: JobPageMessage | null = null): CompletionSignal => ({
  kind: 'complete',
  site: 'saramin',
  frameUrl: `https://www.saramin.co.kr${frame}`,
  page,
});
const applyFrame = (id: number) => `/zf_user/member/apply/complete?rec_idx=${id}`;
const NO_NUMBER = '/zf_user/member/apply/complete';

describe('완료 화면의 공고 번호가 그 공고와 같을 때만 확인된 지원 완료다 (HIS-017, 순차 지원 실측 버그)', () => {
  it('두 탭에 공고를 열고 어느 순서로 지원해도 각자의 회사로 확인된다', () => {
    const tabs = new TabPages();
    tabs.activate(1);
    tabs.posting(1, posting('가상전자', 1));
    tabs.posting(2, posting('가상물산', 2));
    const second = tabs.complete(2, undefined, signal(applyFrame(2)));
    const first = tabs.complete(1, undefined, signal(applyFrame(1)));
    expect(second).toMatchObject({ companies: ['가상물산'], verified: true });
    expect(first).toMatchObject({ companies: ['가상전자'], verified: true });
  });

  it('다른 공고 탭을 열었다가 닫은 뒤 지원해도 지금 탭의 회사로 보낸다', () => {
    const tabs = new TabPages();
    tabs.activate(1);
    tabs.posting(1, posting('가상전자', 1));
    tabs.activate(2);
    tabs.posting(2, posting('가상물산', 2));
    tabs.closed(2);
    tabs.activate(1);
    const message = tabs.complete(1, undefined, signal(applyFrame(1)));
    expect(message).toMatchObject({ companies: ['가상전자'], verified: true });
  });
});

describe('번호가 다르거나 없으면 자동 기록 대상이 아니다 (HIS-017)', () => {
  it('공고 화면에서 읽은 회사를 탭의 기억보다 먼저 쓴다', () => {
    const tabs = new TabPages();
    tabs.posting(1, posting('가상전자', 1));
    const message = tabs.complete(1, undefined, signal(applyFrame(2), posting('가상물산', 2)));
    expect(message).toMatchObject({ companies: ['가상물산'], verified: true });
  });

  it('추천 목록으로 다른 공고에 지원하면(번호가 다름) 회사를 채우지 않고 확인되지 않은 것으로 보낸다', () => {
    const tabs = new TabPages();
    tabs.posting(1, posting('가상전자', 1));
    const message = tabs.complete(1, undefined, signal(applyFrame(9), posting('가상전자', 1)));
    expect(message).toMatchObject({ companies: [], verified: false });
    expect(message?.url).toContain('rec_idx=9');
  });

  it('완료 화면에 공고 번호가 없으면 지금 화면의 공고만 채우고 확인되지 않은 것으로 보낸다', () => {
    const tabs = new TabPages();
    tabs.posting(1, posting('가상전자', 1));
    const message = tabs.complete(1, undefined, signal(NO_NUMBER, posting('가상전자', 1)));
    expect(message).toMatchObject({ companies: ['가상전자'], verified: false });
  });

  it('번호가 없고 화면이 공고가 아니면 탭 · 연 탭의 기억으로 채우지 않는다', () => {
    const tabs = new TabPages();
    tabs.posting(1, posting('가상전자', 1));
    tabs.left(1);
    expect(tabs.complete(1, undefined, signal(NO_NUMBER))?.companies).toEqual([]);
    expect(tabs.complete(9, 1, signal(NO_NUMBER))?.companies).toEqual([]);
  });

  it('공고를 떠난 탭의 완료도 번호가 같을 때만 확인된다', () => {
    const tabs = new TabPages();
    tabs.posting(1, posting('가상전자', 1));
    tabs.left(1);
    expect(tabs.complete(1, undefined, signal(applyFrame(1)))?.verified).toBe(true);
  });
});

describe('완료 화면이 공고 탭 밖에 떠도 추측하지 않는다 (HIS-017)', () => {
  it('새 창은 그 창을 연 탭의 공고와 번호가 같으면 확인된다', () => {
    const tabs = new TabPages();
    tabs.posting(1, posting('가상전자', 1));
    tabs.posting(2, posting('가상물산', 2));
    expect(tabs.complete(9, 1, signal(applyFrame(1)))).toMatchObject({
      companies: ['가상전자'],
      verified: true,
    });
  });

  it('어느 공고인지 모르면 다른 탭의 공고가 하나뿐이어도 회사를 채우지 않는다', () => {
    const tabs = new TabPages();
    tabs.posting(1, posting('가상전자', 1));
    expect(tabs.complete(9, undefined, signal(NO_NUMBER))).toMatchObject({
      companies: [],
      verified: false,
    });
  });

  it('닫은 탭의 공고는 쓰지 않는다', () => {
    const tabs = new TabPages();
    tabs.posting(1, posting('가상전자', 1));
    tabs.closed(1);
    expect(tabs.complete(1, undefined, signal(applyFrame(1)))).toMatchObject({
      companies: [],
      verified: false,
    });
  });
});

describe('같은 공고는 한 번만 자동 기록한다 (HIS-017)', () => {
  it('확인된 지원 완료는 다시 감지해도 보내지 않는다', () => {
    const tabs = new TabPages();
    tabs.posting(1, posting('가상전자', 1));
    expect(tabs.complete(1, undefined, signal(applyFrame(1)))).not.toBeNull();
    expect(tabs.complete(1, undefined, signal(applyFrame(1)))).toBeNull();
  });

  it('확인되지 않은 지원 완료는 지원을 잃지 않게 다시 보낸다 (사람이 확인한다)', () => {
    const tabs = new TabPages();
    tabs.posting(1, posting('가상전자', 1));
    tabs.complete(1, undefined, signal(NO_NUMBER));
    expect(tabs.complete(1, undefined, signal(NO_NUMBER))).not.toBeNull();
  });

  it('service worker가 다시 시작돼도 탭별 공고와 보낸 기록이 이어진다', () => {
    const before = new TabPages();
    before.posting(1, posting('가상전자', 1));
    before.posting(2, posting('가상물산', 2));
    before.complete(1, undefined, signal(applyFrame(1)));
    const restored = TabPages.restore(JSON.parse(JSON.stringify(before.state())));
    expect(restored.complete(1, undefined, signal(applyFrame(1)))).toBeNull();
    expect(restored.complete(2, undefined, signal(applyFrame(2)))?.companies).toEqual(['가상물산']);
  });
});

describe('공고 번호 읽기', () => {
  it.each([
    ['https://www.saramin.co.kr/zf_user/jobs/relay/view?view_type=list&rec_idx=7', '7'],
    ['https://www.jobkorea.co.kr/Recruit/GI_Read/7', '7'],
    ['https://www.jobkorea.co.kr/apply?GI_No=7', '7'],
    ['https://www.wanted.co.kr/wd/7', '7'],
    ['https://www.saramin.co.kr/zf_user/member/apply/complete', null],
    ['not a url', null],
  ])('%s → %s', (url, key) => {
    expect(postingKey(url)).toBe(key);
  });
});

const external: JobPageMessage = {
  type: 'jobPage',
  site: 'careers.example.com',
  url: 'https://careers.example.com/jobs',
  companies: ['가상전자'],
};
const raw = 'https://careers.example.com/jobs?id=1';

describe('외부 사이트 동기화는 페이지를 떠나면 끊긴다', () => {
  it('쿼리만 달라도 다른 페이지로 보고 끊는다, 해시만 다르면 유지한다', () => {
    const tabs = new TabPages();
    tabs.activate(1);
    tabs.posting(1, external, raw);
    expect(tabs.navigating(1, `${raw}#top`)).toBeNull();
    expect(tabs.isExternal(1)).toBe(true);
    expect(tabs.navigating(1, 'https://careers.example.com/jobs?id=2')).toEqual({
      type: 'pageLeft',
    });
    expect(tabs.isExternal(1)).toBe(false);
  });

  it('다른 사이트로 가서 주소를 볼 수 없어도, 탭을 닫아도 끊긴다', () => {
    const tabs = new TabPages();
    tabs.activate(1);
    tabs.posting(1, external, raw);
    expect(tabs.navigating(1, undefined)).toEqual({ type: 'pageLeft' });
    tabs.posting(1, external, raw);
    tabs.closed(1);
    expect(tabs.isExternal(1)).toBe(false);
  });

  it('다른 탭을 보고 돌아와도 유지한다', () => {
    const tabs = new TabPages();
    tabs.activate(1);
    tabs.posting(1, external, raw);
    tabs.activate(2);
    expect(tabs.activate(1)).toEqual(external);
    expect(tabs.isExternal(1)).toBe(true);
  });
});

describe('외부 사이트 지원 완료', () => {
  it('공고 번호가 같아 보여도 외부 사이트 완료는 자동 기록 대상이 아니다', () => {
    const tabs = new TabPages();
    const numbered = { ...external, url: 'https://careers.example.com/wd/5' };
    tabs.posting(1, numbered, numbered.url);
    const message = tabs.complete(1, undefined, {
      kind: 'complete',
      site: 'careers.example.com',
      frameUrl: numbered.url,
      page: numbered,
    });
    expect(message).toMatchObject({ companies: ['가상전자'], verified: false });
  });
});
