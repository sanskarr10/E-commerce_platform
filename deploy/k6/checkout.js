// Checkout flow: register, log in, place an order with an Idempotency-Key, replay it, then watch the saga finish.
//   k6 run -e BASE_URL=http://localhost:8080 deploy/k6/checkout.js
// Stock is finite: every order really reserves stock, so a long run on a small catalog ends in
// "cancelled: out of stock" orders. Those are counted separately and are not errors.
import { check, sleep } from 'k6';
import { Counter } from 'k6/metrics';
import { api, newCustomer, pickProducts, uuidv4 } from './lib.js';

const load = (__ENV.PROFILE || 'smoke') === 'load';
const outcome = new Counter('orders_by_outcome');

export const options = load
  ? {
      scenarios: { checkout: { executor: 'ramping-arrival-rate', startRate: 1, timeUnit: '1s', preAllocatedVUs: 30, maxVUs: 100, stages: [{ target: 5, duration: '1m' }, { target: 5, duration: '2m' }, { target: 0, duration: '30s' }] } },
      thresholds: { checks: ['rate>0.99'], 'http_req_duration{name:POST /api/orders}': ['p(95)<800'] },
    }
  : { vus: 1, iterations: 1, thresholds: { checks: ['rate==1'] } };

const TERMINAL = ['PAID', 'SHIPPED', 'DELIVERED', 'CANCELLED'];

export default function () {
  const token = newCustomer('co');
  const [product] = pickProducts(1);
  if (!product) throw new Error('catalog is empty: run `make seed` first');

  const key = uuidv4();
  const body = { items: [{ product_id: product.id, quantity: 1 }], payment_method: 'tok_success' };
  const created = api('POST', '/api/orders', body, token, { 'Idempotency-Key': key });
  check(created, { 'order created 201': (r) => r.status === 201 });
  const id = created.json('id');

  // Same key again must return the same order, not a second one.
  const replay = api('POST', '/api/orders', body, token, { 'Idempotency-Key': key });
  check(replay, { 'replay 200': (r) => r.status === 200, 'replay same order': (r) => r.status === 200 && r.json('id') === id });

  // The saga (stock -> payment -> PAID) completes asynchronously.
  let status = 'PENDING';
  for (let i = 0; i < 20 && !TERMINAL.includes(status); i += 1) {
    sleep(0.5);
    status = api('GET', `/api/orders/${id}`, null, token).json('status');
  }
  check(status, { 'saga reached a final state': (s) => TERMINAL.includes(s) });
  outcome.add(1, { status });
}
