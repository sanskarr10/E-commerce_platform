// Shared helpers for the k6 scripts. BASE_URL is the gateway (or a storefront origin: both serve /api).
import http from 'k6/http';
import { check, fail } from 'k6';

export const BASE = (__ENV.BASE_URL || 'http://localhost:8080').replace(/\/$/, '');
const JSON_HEADERS = { 'Content-Type': 'application/json' };

export function api(method, path, body, token, extraHeaders = {}) {
  const headers = { ...JSON_HEADERS, ...extraHeaders };
  if (token) headers.Authorization = `Bearer ${token}`;
  return http.request(method, `${BASE}${path}`, body ? JSON.stringify(body) : null, { headers, tags: { name: `${method} ${path.replace(/\/\d+/g, '/:id').split('?')[0]}` } });
}

// Registers a fresh customer and logs in. Each virtual user gets its own account, so runs never collide.
export function newCustomer(tag) {
  const email = `k6-${tag}-${uuidv4().slice(0, 8)}@example.com`;
  const password = 'LoadTest123';
  const reg = api('POST', '/api/users/register', { email, password, full_name: 'k6 user' });
  if (!check(reg, { 'register 201': (r) => r.status === 201 })) fail(`register failed: ${reg.status} ${reg.body}`);
  const login = api('POST', '/api/users/login', { email, password });
  if (!check(login, { 'login 200': (r) => r.status === 200 })) fail(`login failed: ${login.status}`);
  return login.json('access_token');
}

export function pickProducts(count = 1) {
  const res = api('GET', '/api/products?in_stock=true&page_size=50');
  if (res.status !== 200) return [];
  const items = res.json('items') || [];
  const picked = [];
  for (let i = 0; i < Math.min(count, items.length); i += 1) picked.push(items[Math.floor(Math.random() * items.length)]);
  return picked;
}

// RFC 4122 v4 shape from Math.random: unique enough for idempotency keys and test emails, no remote import needed.
export function uuidv4() {
  return 'xxxxxxxx-xxxx-4xxx-yxxx-xxxxxxxxxxxx'.replace(/[xy]/g, (c) => {
    const r = (Math.random() * 16) | 0;
    return (c === 'x' ? r : (r & 0x3) | 0x8).toString(16);
  });
}
