/**
 * Локальный сервер: раздаёт собранное приложение из dist/ и хранит
 * записи в файле data/sleep.json. Только встроенные модули Node.
 *
 * Переменные окружения: PORT, SLEEP_DATA_DIR, NO_OPEN=1.
 */

import { createServer } from 'node:http';
import { createHash } from 'node:crypto';
import { spawn } from 'node:child_process';
import { existsSync, mkdirSync, readFileSync, writeFileSync, renameSync, copyFileSync } from 'node:fs';
import { join, dirname, extname, resolve, sep } from 'node:path';
import { fileURLToPath } from 'node:url';

const ROOT = dirname(fileURLToPath(import.meta.url));
const DIST = join(ROOT, 'dist');
const DATA_DIR = resolve(process.env.SLEEP_DATA_DIR || join(ROOT, 'data'));
const DATA_FILE = join(DATA_DIR, 'sleep.json');
const BACKUP_DIR = join(DATA_DIR, 'backups');
const PORT = Number(process.env.PORT) || 4781;
const ADDRESS = `http://127.0.0.1:${PORT}/`;
const MAX_BODY = 20 * 1024 * 1024;

const TYPES = {
  '.html': 'text/html; charset=utf-8',
  '.js': 'text/javascript; charset=utf-8',
  '.css': 'text/css; charset=utf-8',
  '.png': 'image/png',
  '.webmanifest': 'application/manifest+json',
};

function readData() {
  return existsSync(DATA_FILE) ? readFileSync(DATA_FILE, 'utf8') : '';
}

/** Версия содержимого: не даёт старой вкладке затереть более свежие записи */
function revision(text) {
  return createHash('sha256').update(text).digest('hex').slice(0, 16);
}

/** Раз в день перед первой записью откладывает копию того, что было */
function backupOncePerDay() {
  if (!existsSync(DATA_FILE)) return;
  const now = new Date();
  const day = [now.getFullYear(), now.getMonth() + 1, now.getDate()]
    .map((n) => String(n).padStart(2, '0')).join('-');
  const target = join(BACKUP_DIR, `sleep-${day}.json`);
  if (existsSync(target)) return;
  mkdirSync(BACKUP_DIR, { recursive: true });
  copyFileSync(DATA_FILE, target);
}

/** Через временный файл: оборванная запись не испортит прежние данные */
function writeData(text) {
  mkdirSync(DATA_DIR, { recursive: true });
  backupOncePerDay();
  writeFileSync(DATA_FILE + '.tmp', text);
  renameSync(DATA_FILE + '.tmp', DATA_FILE);
}

function send(res, status, body = '', headers = {}) {
  res.writeHead(status, { 'Cache-Control': 'no-store', ...headers });
  res.end(body);
}

function handleData(req, res) {
  // Свой заголовок не даст чужому сайту из браузера читать и менять записи
  if (req.headers['x-diary-request'] !== '1') return send(res, 403);

  if (req.method === 'GET') {
    const text = readData();
    return send(res, 200, text, { 'Content-Type': TYPES['.webmanifest'], ETag: revision(text) });
  }
  if (req.method !== 'PUT') return send(res, 405);

  const chunks = [];
  let size = 0;
  req.on('data', (chunk) => {
    size += chunk.length;
    if (size > MAX_BODY) req.destroy();
    else chunks.push(chunk);
  });
  req.on('end', () => {
    try {
      const text = Buffer.concat(chunks).toString('utf8');
      const parsed = JSON.parse(text);
      if (!parsed || typeof parsed.entries !== 'object' || !parsed.entries) return send(res, 400);
      if (req.headers['if-match'] !== revision(readData())) return send(res, 409);
      writeData(text);
      send(res, 204, '', { ETag: revision(text) });
    } catch (error) {
      console.error(error);
      send(res, error instanceof SyntaxError ? 400 : 500);
    }
  });
}

function handleStatic(path, res) {
  const file = join(DIST, path === '/' ? 'index.html' : path);
  if (!file.startsWith(DIST + sep) || !existsSync(file) || !TYPES[extname(file)]) return send(res, 404);

  let body = readFileSync(file);
  // По этой метке приложение понимает, что хранить надо в файле,
  // а не в браузере
  if (file === join(DIST, 'index.html')) {
    body = body.toString('utf8').replace('<head>', '<head><meta name="sleep-storage" content="file">');
  }
  send(res, 200, body, { 'Content-Type': TYPES[extname(file)] });
}

function openBrowser() {
  if (process.env.NO_OPEN !== '1') spawn('open', [ADDRESS], { stdio: 'ignore' });
}

const server = createServer((req, res) => {
  // Защита от подмены адреса: отвечаем только на локальные имена
  if (![`127.0.0.1:${PORT}`, `localhost:${PORT}`].includes(req.headers.host)) return send(res, 403);
  try {
    const { pathname } = new URL(req.url, ADDRESS);
    if (pathname === '/api/data') return handleData(req, res);
    if (pathname === '/api/info') return send(res, 200, JSON.stringify({ app: 'sleep-alex' }));
    handleStatic(decodeURIComponent(pathname), res);
  } catch (error) {
    console.error(error);
    send(res, 500);
  }
});

server.on('error', async (error) => {
  if (error.code !== 'EADDRINUSE') throw error;
  const info = await fetch(ADDRESS + 'api/info').then((r) => r.json()).catch(() => null);
  if (info?.app === 'sleep-alex') {
    console.log('Дневник сна уже запущен — открываю его.');
    openBrowser();
  } else {
    console.error(`Порт ${PORT} занят другой программой.`);
    process.exitCode = 1;
  }
});

server.listen(PORT, '127.0.0.1', () => {
  console.log(`Дневник сна: ${ADDRESS}\nЗаписи: ${DATA_FILE}\nЧтобы остановить, закройте это окно.`);
  openBrowser();
});
