// Будит телефоны семьи: сообщения через APNs, звонки через VoIP (CallKit).
// Содержимого сообщений здесь нет: сервер переписки сам его не видит.
//
// POST /_matrix/push/v1/notify   от Tuwunel, только изнутри сервера
// POST /svoi/voip                телефон называет адрес для звонков
// POST /svoi/voip/remove         телефон вышел из аккаунта
// POST /svoi/ring                звонящий просит разбудить участников чата
// POST /svoi/quiet               телефон просит не звенеть о чате до срока
// POST /svoi/test                телефон просит проверить уведомление или вызов
import http from 'node:http';
import http2 from 'node:http2';
import fs from 'node:fs';
import { createPrivateKey, sign } from 'node:crypto';

const env = process.env;
const PORT = Number(env.PORT ?? 8090);
const MATRIX = env.MATRIX ?? 'http://127.0.0.1:8008';
const APNS = env.APNS ?? 'https://api.push.apple.com';
const BUNDLE = 'com.baturinigor.svoi';
const STORE = `${env.DATA ?? '/data'}/voip.json`;
const { key: KEY, keyId: KEY_ID, team: TEAM } = JSON.parse(
  fs.readFileSync(env.APNS_KEY ?? '/data/apns.json', 'utf8'),
);
const privateKey = createPrivateKey(KEY);

/** @type {Record<string, {user: string, device: string}>} адрес → чей он */
let voip = {};
try {
  voip = JSON.parse(fs.readFileSync(STORE, 'utf8'));
} catch {
  // Первый запуск: телефонов ещё нет.
}
const save = () => {
  fs.writeFileSync(`${STORE}.new`, JSON.stringify(voip), { mode: 0o600 });
  fs.renameSync(`${STORE}.new`, STORE);
};

/** @type {Record<string, Record<string, number>>} адрес → чат → до какого времени молчать */
const QUIET = `${env.DATA ?? '/data'}/quiet.json`;
let quiet = {};
try {
  quiet = JSON.parse(fs.readFileSync(QUIET, 'utf8'));
} catch {
  // Никто ещё не просил тишины.
}
const saveQuiet = () => {
  fs.writeFileSync(`${QUIET}.new`, JSON.stringify(quiet), { mode: 0o600 });
  fs.renameSync(`${QUIET}.new`, QUIET);
};
/** Срок следит сервер: закрытое приложение само звук не вернёт. */
function isQuiet(token, room) {
  const until = quiet[token]?.[room];
  if (!until) return false;
  if (until > Date.now()) return true;
  delete quiet[token][room];
  if (!Object.keys(quiet[token]).length) delete quiet[token];
  saveQuiet();
  return false;
}

// Пропуск для Apple живёт час, выпускать его чаще раза в 20 минут нельзя.
let pass = { at: 0, text: '' };
function bearer() {
  const now = Math.floor(Date.now() / 1000);
  if (now - pass.at > 2400) {
    const part = (x) => Buffer.from(JSON.stringify(x)).toString('base64url');
    const body = `${part({ alg: 'ES256', kid: KEY_ID })}.${part({ iss: TEAM, iat: now })}`;
    const mark = sign('sha256', Buffer.from(body), {
      key: privateKey,
      dsaEncoding: 'ieee-p1363',
    });
    pass = { at: now, text: `${body}.${mark.toString('base64url')}` };
  }
  return pass.text;
}

let link;
function apple() {
  if (link && !link.closed && !link.destroyed) return link;
  const fresh = http2.connect(APNS);
  fresh.on('error', (e) => console.error('Apple:', e.message));
  for (const end of ['goaway', 'close', 'error']) {
    fresh.on(end, () => {
      if (link === fresh) link = undefined;
    });
  }
  // Пока никто не пишет, соединение не должно держать обрыв незамеченным.
  fresh.setTimeout(60_000, () => fresh.close());
  return (link = fresh);
}

const wait = (ms) => new Promise((done) => setTimeout(done, ms));

/** Отправляет уведомление. Возвращает false, если телефона больше нет. */
async function push(token, headers, payload) {
  for (const pause of [0, 500, 2000]) {
    if (pause) await wait(pause);
    const { status, reason } = await send(token, headers, payload);
    // Молчащее соединение мертво: следующая попытка идёт по новому.
    if (status === 0) {
      link?.destroy();
      link = undefined;
    }
    if (status === 200) return true;
    console.error('Apple ответила', status, reason);
    if (status === 410 || reason === 'BadDeviceToken') return false;
    // Обрыв и перегрузка проходят сами, остальное повтор не исправит.
    if (status !== 0 && status !== 429 && status < 500) return null;
  }
  return null;
}

/** Один запрос к Apple. Без ответа status равен 0. */
function send(token, headers, payload) {
  return new Promise((resolve) => {
    const request = apple().request({
      ':method': 'POST',
      ':path': `/3/device/${token}`,
      authorization: `bearer ${bearer()}`,
      ...headers,
    });
    let status = 0;
    let text = '';
    // Звонок не ждёт: лучше быстро попробовать ещё раз.
    const patience = headers['apns-push-type'] === 'voip' ? 3000 : 10_000;
    request.setTimeout(patience, () => request.close());
    request.on('response', (h) => (status = h[':status']));
    request.on('data', (d) => (text += d));
    request.on('error', (e) => console.error('Apple:', e.message));
    request.on('close', () => {
      let reason = '';
      try {
        reason = JSON.parse(text).reason ?? '';
      } catch {
        // Удачный ответ пустой.
      }
      resolve({ status, reason });
    });
    request.end(JSON.stringify(payload));
  });
}

const isToken = (x) => typeof x === 'string' && /^[0-9a-f]{32,200}$/i.test(x);
const isId = (x) => typeof x === 'string' && x.length > 0 && x.length < 256;

/** Звонивший помечает пропущенный звонок снаружи шифра. */
const isMissedCall = (n) => n.content?.['m.relates_to']?.rel_type === 'ru.svoi.missed';

async function notify({ notification: n }) {
  const rejected = [];
  const unread = n.counts?.unread ?? 0;
  await Promise.all(
    (n.devices ?? []).map(async ({ pushkey, data }) => {
      if (!isToken(pushkey)) return rejected.push(pushkey);
      const aps = { badge: unread };
      // О пропущенном звонке говорим и в чате «Без звука».
      const loud = Boolean(n.event_id) && (isMissedCall(n) || !isQuiet(pushkey, n.room_id));
      if (loud) {
        const name = data?.names ? n.sender_display_name : undefined;
        const group = data?.names ? n.room_name : undefined;
        aps.alert = {
          title: name ?? 'Свои',
          ...(group && group !== name ? { subtitle: group } : {}),
          body: isMissedCall(n) ? 'Пропущенный звонок' : 'Новое сообщение',
        };
        aps.sound = 'default';
        aps['thread-id'] = n.room_id;
        // Приложение, если живо, успеет скачать сообщение заранее.
        aps['content-available'] = 1;
      }
      const alive = await push(
        pushkey,
        {
          'apns-topic': BUNDLE,
          // Счётчик меняется и без звука, а «background» Apple придерживает.
          'apns-push-type': 'alert',
          'apns-priority': loud ? '10' : '5',
          'apns-expiration': String(Math.floor(Date.now() / 1000) + 86400),
        },
        { aps, room_id: n.room_id },
      );
      if (alive === false) {
        rejected.push(pushkey);
        if (quiet[pushkey]) {
          delete quiet[pushkey];
          saveQuiet();
        }
      }
    }),
  );
  return { rejected };
}

/** Спрашивает Tuwunel от имени того, кто прислал запрос. */
async function matrix(path, auth, body) {
  const answer = await fetch(`${MATRIX}/_matrix/client/v3${path}`, {
    method: body ? 'POST' : 'GET',
    headers: { authorization: auth, 'content-type': 'application/json' },
    body: body && JSON.stringify(body),
    signal: AbortSignal.timeout(8000),
  });
  if (!answer.ok) throw Object.assign(new Error('нет доступа'), { code: 403 });
  return answer.json();
}

/** Телефон, отключённый от аккаунта, больше не звонит. */
async function living(targets, auth) {
  if (!targets.length) return targets;
  const people = Object.fromEntries(targets.map(([, who]) => [who.user, []]));
  let known;
  try {
    known = (await matrix('/keys/query', auth, { device_keys: people })).device_keys ?? {};
  } catch {
    // Лучше лишний звонок, чем пропущенный.
    return targets;
  }
  // Адрес остаётся записанным: только что вошедший телефон мог ещё не успеть
  // выложить свои ключи.
  return targets.filter(([, who]) => {
    const devices = known[who.user];
    return !devices || Object.hasOwn(devices, who.device);
  });
}

async function ring(body, auth) {
  const { room_id, call_id, video, name } = body;
  if (!isId(room_id) || !isId(call_id)) throw Object.assign(new Error('что звонит?'), { code: 400 });
  const me = await matrix('/account/whoami', auth);
  // Не участник чата эту страницу не получит, значит и позвонить не сможет.
  const { joined } = await matrix(`/rooms/${encodeURIComponent(room_id)}/joined_members`, auth);
  const title = isId(name) ? name : (joined[me.user_id]?.display_name ?? 'Свои');
  const targets = await living(
    Object.entries(voip).filter(
      ([, who]) => who.user !== me.user_id && Object.hasOwn(joined, who.user),
    ),
    auth,
  );
  const results = await Promise.all(
    targets.map(async ([token]) => {
      const alive = await push(
        token,
        {
          'apns-topic': `${BUNDLE}.voip`,
          'apns-push-type': 'voip',
          'apns-priority': '10',
          // Опоздавший вызов никому не нужен.
          'apns-expiration': '0',
        },
        { aps: {}, room_id, call_id, video: video === true, name: title },
      );
      if (alive === false) delete voip[token];
      return alive;
    }),
  );
  if (results.includes(false)) save();
  return { woken: results.filter((r) => r === true).length };
}

async function register({ token }, auth) {
  if (!isToken(token)) throw Object.assign(new Error('плохой адрес'), { code: 400 });
  const me = await matrix('/account/whoami', auth);
  for (const [old, who] of Object.entries(voip)) {
    if (who.user === me.user_id && who.device === me.device_id) delete voip[old];
  }
  voip[token] = { user: me.user_id, device: me.device_id };
  save();
  return {};
}

/** Тишина в одном чате до срока. until 0 возвращает звук. */
async function hush({ token, room_id, until }, auth) {
  if (!isToken(token) || !isId(room_id) || !Number.isFinite(until)) {
    throw Object.assign(new Error('что заглушить?'), { code: 400 });
  }
  await matrix('/account/whoami', auth);
  // Дольше месяца тишину на время не держим: это уже «пока не включу».
  const limit = Date.now() + 31 * 86400_000;
  if (until > Date.now()) {
    if (Object.keys(quiet[token] ?? {}).length >= 200) {
      throw Object.assign(new Error('слишком много'), { code: 400 });
    }
    (quiet[token] ??= {})[room_id] = Math.min(until, limit);
  } else if (quiet[token]) {
    delete quiet[token][room_id];
    if (!Object.keys(quiet[token]).length) delete quiet[token];
  }
  saveQuiet();
  return {};
}

/** Когда человек последний раз просил проверку: частить незачем. */
const tested = new Map();

/** Пробное уведомление или вызов на телефон, который его попросил. */
async function test({ token, call }, auth) {
  if (!isToken(token)) throw Object.assign(new Error('плохой адрес'), { code: 400 });
  const me = await matrix('/account/whoami', auth);
  if (call && voip[token]?.user !== me.user_id) {
    throw Object.assign(new Error('чужой адрес'), { code: 403 });
  }
  const now = Date.now();
  if (now - (tested.get(me.user_id) ?? 0) < 8000) {
    throw Object.assign(new Error('слишком часто'), { code: 429 });
  }
  tested.set(me.user_id, now);
  // За это время человек успевает заблокировать экран.
  await wait(5000);
  const alive = call
    ? await push(
        token,
        {
          'apns-topic': `${BUNDLE}.voip`,
          'apns-push-type': 'voip',
          'apns-priority': '10',
          'apns-expiration': '0',
        },
        { aps: {}, call_id: `test-${now}`, video: false, name: 'Проверка звонка' },
      )
    : await push(
        token,
        {
          'apns-topic': BUNDLE,
          'apns-push-type': 'alert',
          'apns-priority': '10',
          'apns-expiration': String(Math.floor(now / 1000) + 60),
        },
        {
          aps: {
            alert: { title: 'Свои', body: 'Проверка: уведомления приходят' },
            sound: 'default',
          },
        },
      );
  return { accepted: alive === true };
}

function remove({ token }) {
  if (isToken(token) && Object.hasOwn(voip, token)) {
    delete voip[token];
    save();
  }
  return {};
}

const routes = {
  '/_matrix/push/v1/notify': notify,
  '/svoi/voip': register,
  '/svoi/voip/remove': remove,
  '/svoi/ring': ring,
  '/svoi/quiet': hush,
  '/svoi/test': test,
};

http
  .createServer(async (request, response) => {
    const reply = (code, body) => {
      response.writeHead(code, { 'content-type': 'application/json' });
      response.end(JSON.stringify(body));
    };
    const route = request.method === 'POST' && Object.hasOwn(routes, request.url) && routes[request.url];
    if (!route) return reply(404, {});
    try {
      let text = '';
      for await (const part of request) {
        text += part;
        if (text.length > 65536) return reply(413, {});
      }
      reply(200, await route(JSON.parse(text), request.headers.authorization ?? ''));
    } catch (e) {
      console.error(request.url, e.message);
      if (!response.headersSent) reply(e.code >= 400 && e.code < 500 ? e.code : 500, {});
    }
  })
  .listen(PORT, '127.0.0.1', () => console.log('Уведомления готовы'));

// Верный ключ Apple узнаёт сразу: отвечает, что такого телефона нет.
send('0'.repeat(64), { 'apns-topic': BUNDLE, 'apns-push-type': 'alert' }, { aps: {} }).then(
  ({ status, reason }) => {
    const good = reason === 'BadDeviceToken' || status === 200;
    console.log(good ? 'КЛЮЧ APPLE ПРИНЯТ' : `КЛЮЧ APPLE НЕ ПРИНЯТ: ${status} ${reason}`);
  },
);
