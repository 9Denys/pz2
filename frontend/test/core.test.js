import test from 'node:test';
import assert from 'node:assert/strict';
import { EventEmitter } from 'node:events';
import { Interface } from 'ethers';
import abi from '../src/abi.json' with { type: 'json' };
import { campaignActions, campaignInput, etherInput, pageCursor, progress } from '../src/model.js';
import { deployedAddresses, networkName, readPage } from '../src/contracts.js';
import { explain } from '../src/errors.js';
import { identity, sessionClock, watchWallet } from '../src/wallet.js';

const a = '0x0000000000000000000000000000000000000001';
const b = '0x0000000000000000000000000000000000000002';
const c = '0x0000000000000000000000000000000000000003';

test('ETH input uses exact integer arithmetic and rejects invalid decimals', () => {
  assert.equal(etherInput('0.000000000000000001'), 1n);
  assert.equal(etherInput('99999999999999999.999999999999999999'), 99999999999999999999999999999999999n);
  for (const text of ['0', '1e-3', '-1', '1,5', 'NaN', '0.0000000000000000001', '9'.repeat(80)]) {
    assert.throws(() => etherInput(text));
  }
});

test('campaign validation measures UTF-8 bytes and compares UTC seconds to block time', () => {
  const deadline = '2030-01-01T12:00';
  const seconds = BigInt(new Date(deadline).getTime() / 1000);
  const fields = { title: 'é'.repeat(40), description: '🙂'.repeat(128), goal: '1', deadline };
  assert.equal(campaignInput(fields, seconds - 1n)[3], seconds);
  assert.throws(() => campaignInput(fields, seconds), /latest block/);
  assert.throws(() => campaignInput({ ...fields, title: fields.title + 'x' }, seconds - 1n), /UTF-8/);
  assert.throws(() => campaignInput({ ...fields, description: fields.description + 'x' }, seconds - 1n), /UTF-8/);
  assert.throws(() => campaignInput({ ...fields, title: ' ' }, seconds - 1n), /Title/);
});

test('progress label can exceed 100 while the bar is capped', () => {
  assert.deepEqual(progress(15n * 10n ** 20n, 10n * 10n ** 20n), { label: '150%', width: 100 });
  assert.deepEqual(progress(1n, 3n), { label: '33.33%', width: 33.33 });
});

test('deadline, pause and recorded rights determine available actions', () => {
  const base = { state: 0n, creator: a, deadline: 10n };
  const user = { account: a, time: 9n, paused: false, contributor: false, creator: false };
  assert.deepEqual(campaignActions(base, { ...user, contributor: true }), ['contribute']);
  assert.deepEqual(campaignActions(base, { ...user, paused: true, time: 10n }), ['finalizeCampaign']);
  assert.deepEqual(campaignActions({ ...base, state: 1n }, user, [2n, false]), ['withdrawFunds', 'claimReward']);
  assert.deepEqual(campaignActions({ ...base, state: 2n }, user, [2n, false]), ['claimRefund']);
  assert.deepEqual(campaignActions({ ...base, state: 2n }, user, [0n, false]), []);
  assert.deepEqual(campaignActions({ ...base, state: 3n }, user, [2n, true]), []);
});

test('deployment validation distinguishes wrong network, unconfigured Sepolia and duplicate addresses', () => {
  const config = { chainId: 31337, contracts: { CreatorRegistry: a, RewardToken: b, CampaignManager: c } };
  assert.deepEqual(deployedAddresses(config, 31337n), [a, b, c]);
  assert.throws(() => deployedAddresses(config, 1n), /Select Anvil/);
  assert.throws(() => deployedAddresses(null, 11155111n), /No deployment.*Sepolia/);
  assert.throws(() => deployedAddresses({ ...config, contracts: { ...config.contracts, RewardToken: a } }, 31337n), /invalid/);
  assert.equal(networkName(1n), 'Unsupported network');
});

test('decodes custom errors using the generated ABI and handles wallet rejection', () => {
  const manager = new Interface(abi.CampaignManager);
  const data = manager.encodeErrorResult('NoContribution', [1n, b]);
  assert.match(explain({ info: { error: { data } } }), /no remaining contribution/);
  assert.match(explain({ data: manager.encodeErrorResult('EnforcedPause', []) }), /paused/);
  assert.match(explain({ code: 4001 }), /declined/);
  assert.match(explain({ code: 'INSUFFICIENT_FUNDS' }), /fee/);
  assert.match(explain({ code: 'TRANSACTION_REPLACED' }), /replaced/);
});

test('account and chain events retire old sessions and dispose wallet listeners', async () => {
  const wallet = new EventEmitter();
  let accounts = [a];
  let chain = '0x7a69';
  wallet.request = async ({ method }) => method === 'eth_chainId' ? chain : accounts;
  const clock = sessionClock();
  const first = clock.next();
  const stop = watchWallet(wallet, () => clock.next(), () => clock.next());
  assert.deepEqual(await identity(wallet), { account: a, chain: 31337n });
  accounts = [b];
  wallet.emit('accountsChanged', accounts);
  assert.equal(clock.current(first), false);
  chain = '0xaa36a7';
  wallet.emit('chainChanged', chain);
  assert.deepEqual(await identity(wallet), { account: b, chain: 11155111n });
  stop();
  assert.equal(wallet.listenerCount('accountsChanged') + wallet.listenerCount('chainChanged') + wallet.listenerCount('disconnect'), 0);
});

test('page cursor preserves bigint IDs and stops at the terminal cursor', async () => {
  const start = 9007199254740993n;
  const manager = { getCampaigns: async (id, limit) => {
    assert.equal(id, start);
    assert.equal(limit, 6n);
    return [[{ title: 'Actual fields' }, { get title() { throw new Error('UTF-8'); } }], 0n];
  } };
  const { rows, next } = await readPage(manager, start, 6n);
  assert.equal(rows[0].id, start);
  assert.deepEqual(rows[1], { id: start + 1n, unreadable: true });
  assert.deepEqual(pageCursor([1n, start], next, 'next'), [1n, start]);
  assert.deepEqual(pageCursor([1n, start], 0n, 'previous'), [1n]);
});
