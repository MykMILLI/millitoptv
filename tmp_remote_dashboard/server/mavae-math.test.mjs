import test from 'node:test';
import assert from 'node:assert/strict';
import { evaluate, verifiedMath, mathDirect, payment, runCalculate, fmt } from './mavae-math.mjs';

test('evaluate handles precedence, percent, powers and unary minus', () => {
  assert.equal(evaluate('2 + 3 * 4'), 14);
  assert.equal(evaluate('(2 + 3) * 4'), 20);
  assert.equal(evaluate('15% * 4200'), 630);
  assert.equal(evaluate('2 ^ 10'), 1024);
  assert.equal(evaluate('-3 + 5'), 2);
  assert.equal(evaluate('4,200 / 7'), 600);
  assert.equal(evaluate('12 x 8.5'), 102);
  assert.equal(evaluate('100 divided by 8'), 12.5);
});

test('evaluate refuses anything that is not plain arithmetic', () => {
  for (const bad of ['process.exit()', '2 + a', '1/0', '(1 + 2', '', '2 ** 3 )', 'x'.repeat(300)]) assert.equal(evaluate(bad), null, bad);
});

test('percent of, change, totals and recurring amounts', () => {
  assert.deepEqual(verifiedMath('what is 15% of $4,200?'), ['15% of $4,200.00 = $630.00']);
  assert.match(verifiedMath('revenue went from 4200 to 5100, what percent change')[0], /\(21\.43%\)/);
  assert.match(verifiedMath('add up 1200, 450 and 300')[0], /= 1,950$/);
  assert.match(verifiedMath('$450 a month for 3 years')[0], /\$16,200\.00 total/);
});

test('loan payment matches the standard formula', () => {
  const pay = payment(20000, 6, 5);
  assert.ok(Math.abs(pay - 386.66) < 0.01);
  assert.match(verifiedMath('loan payment on $20,000 at 6% for 5 years')[0], /\$386\.66 per month/);
});

test('dates and ranges are not treated as sums', () => {
  assert.deepEqual(verifiedMath('the migration is 12/18 to 12/20, Dec 3 meeting'), []);
  assert.deepEqual(verifiedMath('open 8-10 on weekdays'), []);
});

test('mathDirect answers bare sums only', () => {
  assert.equal(mathDirect("what's 15% of 4200?"), '15% of 4,200 is 630.');
  assert.equal(mathDirect('what is 12 * 8.5'), '12 * 8.5 is 102.');
  assert.equal(mathDirect('what should we do about the budget for the Akron renovation'), null);
});

test('calculate tool and formatter', () => {
  assert.equal(runCalculate({ expression: '(4200-350)/7' }), '550');
  assert.match(runCalculate({ expression: 'drop table' }), /could not/);
  assert.equal(fmt(1234.5), '1,234.5');
  assert.equal(fmt(1234.5, true), '$1,234.50');
});
