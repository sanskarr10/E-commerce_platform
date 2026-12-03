// Read-heavy traffic: the catalog is what most visitors do. Run against the gateway (or the mock API).
//   k6 run deploy/k6/browse.js
//   k6 run -e BASE_URL=http://shop.localtest.me -e PROFILE=smoke deploy/k6/browse.js
// PROFILE=smoke (default in CI): 5 s, 1 VU, proves the script and endpoints work.
// PROFILE=load: ramps to 50 VUs; the thresholds below are the SLO this stack should hold on a laptop-sized cluster.
import { check, sleep } from 'k6';
import { api, pickProducts } from './lib.js';

const load = (__ENV.PROFILE || 'smoke') === 'load';

export const options = load
  ? {
      stages: [
        { duration: '30s', target: 20 },
        { duration: '2m', target: 50 },
        { duration: '30s', target: 0 },
      ],
      thresholds: { http_req_failed: ['rate<0.01'], 'http_req_duration{name:GET /api/products}': ['p(95)<400'] },
    }
  : {
      vus: 1,
      duration: '5s',
      thresholds: { http_req_failed: ['rate==0'], http_req_duration: ['p(95)<1000'] },
    };

export default function () {
  const list = api('GET', '/api/products?page_size=20&sort=price_asc');
  check(list, { 'list 200': (r) => r.status === 200, 'has items': (r) => r.status === 200 && (r.json('items') || []).length > 0 });

  const cats = api('GET', '/api/products/categories');
  check(cats, { 'categories 200': (r) => r.status === 200 });

  const [p] = pickProducts(1);
  if (p) check(api('GET', `/api/products/${p.id}`), { 'detail 200': (r) => r.status === 200 });

  check(api('GET', '/api/products?q=a'), { 'search 200': (r) => r.status === 200 });
  sleep(1);
}
