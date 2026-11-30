import { describeState, type ConnectionState } from '@/lib/native';
import { RESCAN } from '@/lib/postingWatch';
import { DEFAULT_CONFIG, domainSite } from '@/lib/siteConfig';
import type { TabPagesState } from '@/lib/tabPages';

/** 외부 사이트 탭을 읽는다. 이미 들어간 스크립트가 있으면 다시 읽게 하고, 없으면 넣는다. 팝업을 열면 그 탭에 activeTab 권한이 생긴다 */
async function syncTab(tabId: number) {
  const answered = await browser.tabs.sendMessage(tabId, RESCAN).catch(() => false);
  if (answered) return;
  await browser.scripting.executeScript({
    target: { tabId, allFrames: true },
    files: ['/content-scripts/external.js'],
  });
}

/** 동기화 버튼 · 안내 한 줄 */
function bindSync(tabId: number, syncing: boolean) {
  const button = document.querySelector<HTMLButtonElement>('#sync-button')!;
  const status = document.querySelector('#sync-status')!;
  button.textContent = syncing ? '동기화 중 · 다시 읽기' : '동기화';
  status.textContent = syncing
    ? '이 페이지를 떠나면 동기화가 끊깁니다.'
    : '이 페이지의 공고를 읽어 채우미 카드를 엽니다.';
  button.onclick = async () => {
    button.disabled = true;
    try {
      await syncTab(tabId);
      button.textContent = '동기화 중 · 다시 읽기';
      status.textContent = '읽었습니다. 채우미 카드를 확인하세요. 페이지를 떠나면 끊깁니다.';
    } catch {
      status.textContent = '이 페이지는 읽을 수 없습니다. 카드에 회사명을 직접 입력하세요.';
    }
    button.disabled = false;
  };
}

/** 외부 사이트: https이고 지정 도메인이 아님 */
const isExternalUrl = (url: string | undefined) =>
  !!url?.startsWith('https://') && domainSite(url, DEFAULT_CONFIG) === null;

/** 외부 사이트면 동기화 버튼을 보인다 */
async function renderSync() {
  const [tab] = await browser.tabs.query({ active: true, currentWindow: true });
  const tabId = tab?.id;
  if (tabId === undefined || !isExternalUrl(tab?.url)) return;
  document.querySelector<HTMLElement>('#sync')!.hidden = false;
  const { tabPages } = await browser.storage.session.get('tabPages');
  const urls = (tabPages as TabPagesState | undefined)?.externalUrls ?? [];
  bindSync(
    tabId,
    urls.some(([id]) => id === tabId),
  );
}

/** 확장 아이콘 팝업: 앱 연결 상태, 외부 사이트 동기화, 설정에 추가된 사이트의 권한 승인 (WEB-002 · SET-005) */
async function render() {
  const { connection, missingOrigins } = await browser.storage.session.get([
    'connection',
    'missingOrigins',
  ]);
  const state = (connection as ConnectionState | undefined) ?? { kind: 'connecting' };
  document.querySelector('#connection')!.textContent = describeState(state);

  const missing = (missingOrigins as string[] | undefined) ?? [];
  const section = document.querySelector<HTMLElement>('#permissions')!;
  section.hidden = missing.length === 0;
  document
    .querySelector('#origins')!
    .replaceChildren(
      ...missing.map((origin) =>
        Object.assign(document.createElement('li'), { textContent: origin }),
      ),
    );
  // 권한 요청은 사용자 클릭 안에서만 할 수 있다. 승인하면 background가 콘텐츠 스크립트를 다시 등록한다
  document.querySelector<HTMLButtonElement>('#grant')!.onclick = async () => {
    await browser.permissions.request({ origins: missing });
    await render();
  };
  await renderSync();
}

void render();
