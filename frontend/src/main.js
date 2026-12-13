import { BrowserProvider, JsonRpcProvider, formatEther, getAddress, ZeroAddress } from 'ethers';
import { campaignActions, campaignInput, etherInput, pageCursor, PAGE, UINT256_MAX } from './model.js';
import { networkName, openSystem, profile, readCampaign, readPage, watchSystem } from './contracts.js';
import { discoverMetaMask, identity, sessionClock, watchWallet } from './wallet.js';
import { explain } from './errors.js';
import { node, renderView } from './ui.js';
import './styles.css';

const deploymentFiles = import.meta.glob('../../deployments/*.json', { eager: true, import: 'default' });
const findDeployment = (chain) => deploymentFiles[`../../deployments/${chain}.json`];
const rpcUrl = import.meta.env.VITE_ANVIL_RPC_URL || 'http://127.0.0.1:8545';
const localUrl = /^http:\/\/127\.0\.0\.1:\d{1,5}\/?$/.test(rpcUrl);
const byId = (id) => document.getElementById(id);
const clock = sessionClock();
const routes = ['campaigns', 'create', 'activity', 'admin'];
const shortened = (address) => `${address.slice(0, 8)}…${address.slice(-4)}`;
let wallet, context, stopWallet;
let chain = 31337n;
let loading = true;
let notice = '';
let tx = null;
let stack = [1n];
let viewVersion = 0;
let viewData = {};
let lastRoute = '';

function route() {
  const value = location.hash.slice(1);
  const match = /^campaign\/([1-9]\d{0,77})$/.exec(value);
  if (match && BigInt(match[1]) <= UINT256_MAX) return { route: 'campaign', id: BigInt(match[1]) };
  return { route: routes.includes(value) ? value : 'campaigns' };
}

function render(preserve = true) {
  const box = byId('view');
  const active = document.activeElement;
  const focused = box.contains(active) ? active.name : null;
  const fields = preserve ? [...box.querySelectorAll('input,textarea')].map((el) => [el.name, el.value]) : [];
  const target = route();
  const ready = Boolean(context?.ready);
  const account = ready ? context.account : null;
  const state = {
    ...target, loading, ready, account, depth: stack.length, rows: [], next: 0n, ...viewData,
    busy: Boolean(context?.busy),
  };
  byId('breadcrumb').textContent = `Workspace / ${({ campaigns: 'Campaigns', create: 'Create', activity: 'My Activity', admin: 'Admin', campaign: 'Campaign details' })[target.route]}`;
  byId('network').textContent = networkName(chain);
  byId('node-status').textContent = ready ? `${networkName(chain)} connected` : (loading ? 'Checking network…' : 'Network unavailable');
  document.querySelector('.status-dot').classList.toggle('ready', ready);
  byId('admin-link').hidden = !ready || !state.admin;
  for (const nav of document.querySelectorAll('nav a')) {
    const current = nav.hash === `#${target.route === 'campaign' ? 'campaigns' : target.route}`;
    if (current) nav.setAttribute('aria-current', 'page');
    else nav.removeAttribute('aria-current');
  }
  const connect = byId('connect');
  const known = context?.account;
  connect.textContent = known ? shortened(known) : 'Connect Wallet';
  connect.dataset.action = known ? 'copy' : 'connect';
  connect.title = known ? `Copy ${known}` : 'Connect MetaMask';
  connect.setAttribute('aria-label', connect.title);
  const retry = node('button', { 'data-action': 'retry' }, 'Retry connection');
  const switchButton = wallet && chain !== 31337n && localUrl
    ? node('button', { 'data-action': 'switch' }, 'Switch to Anvil') : null;
  byId('session').replaceChildren(
    ...(notice ? [node('div', { class: `notice ${ready ? '' : 'warning'}`, role: 'status' }, notice,
      node('span', { class: 'actions' }, switchButton, !ready && !loading ? retry : null))]
      : [node('div', { class: 'notice' }, account ? node('span', {}, 'Wallet ', node('span', { class: 'mono' }, shortened(account)))
        : 'Read-only view. Connect MetaMask to contribute or manage campaigns.',
      account && state.eth != null ? node('span', { class: 'mono' }, `${formatEther(state.eth)} ETH · ${formatEther(state.cfr)} CFR`) : null)]),
    ...(state.paused ? [node('div', { class: 'notice warning' }, 'Campaign operations are paused. Reading and finalization remain available.')] : []));
  const status = byId('tx');
  status.hidden = !tx;
  if (tx) {
    const hash = tx.hash ? (chain === 11155111n
      ? node('a', { href: `https://sepolia.etherscan.io/tx/${tx.hash}`, target: '_blank', rel: 'noopener noreferrer', class: 'mono' }, tx.hash)
      : node('div', { class: 'mono' }, tx.hash)) : null;
    status.replaceChildren(node('div', { class: `notice ${tx.state === 'Failed' ? 'error' : tx.state === 'Confirmed' ? 'success' : 'warning'}` },
      node('div', {}, node('strong', {}, tx.state), tx.message ? ` · ${tx.message}` : '', hash),
      tx.campaign ? node('a', { href: `#campaign/${tx.campaign}`, class: 'button' }, 'Open campaign') : null));
  }
  renderView(box, state);
  for (const [name, value] of fields) {
    const input = [...box.querySelectorAll('input,textarea')].find((el) => el.name === name);
    if (input) input.value = value;
    if (input && focused === name) input.focus({ preventScroll: true });
  }
}

async function refresh(c = context) {
  if (!c?.system || !clock.current(c.epoch)) return;
  if (c.reading) { c.again = true; return; }
  c.reading = true;
  const version = viewVersion;
  const target = route();
  try {
    const { manager, provider } = c.system;
    const [block, roles, paused] = await Promise.all([
      provider.getBlock('latest'), profile(c.system, c.account), manager.paused(),
    ]);
    if (!block) throw new Error('No current block');
    let page = {};
    if (target.route === 'campaign') {
      const [campaign, position] = await Promise.all([
        readCampaign(manager, target.id), c.account ? manager.getContribution(target.id, c.account) : null,
      ]);
      page = { campaign, position };
    } else if (target.route === 'campaigns' || (target.route === 'activity' && c.account)) {
      page = await readPage(manager, stack.at(-1), PAGE);
      if (target.route === 'activity') {
        page.positions = new Map(await Promise.all(page.rows.map(async (row) => [row.id, await manager.getContribution(row.id, c.account)])));
      }
    }
    if (!clock.current(c.epoch) || version !== viewVersion) return;
    c.ready = true;
    loading = false;
    notice = !wallet ? 'MetaMask was not detected. You can browse this deployment in read-only mode.' : '';
    viewData = { ...roles, paused, time: BigInt(block.timestamp), ...page };
    if (!c.stopPoll) c.stopPoll = watchSystem(c.system, block.number, ({ reset }) => {
      if (reset) void start();
      else void refresh(c);
    }, (error) => {
      if (!clock.current(c.epoch)) return;
      c.ready = false;
      notice = explain(error);
      viewData = {};
      render();
    });
    render();
  } catch (error) {
    if (!clock.current(c.epoch) || version !== viewVersion) return;
    loading = false;
    if (target.route === 'campaign' && error.code === 'CALL_EXCEPTION') {
      viewData = { ...viewData, campaign: null, position: null };
    } else {
      c.ready = false;
      viewData = {};
      notice = explain(error);
    }
    render();
  } finally {
    c.reading = false;
    if (c.again) { c.again = false; void refresh(c); }
  }
}

async function start(prompt = false, disconnected = false) {
  context?.stopPoll?.();
  context?.provider?.destroy();
  const c = { epoch: clock.next() };
  context = c;
  viewVersion++;
  stack = [1n];
  viewData = {};
  tx = null;
  notice = disconnected ? 'MetaMask disconnected. Reconnect when the wallet is ready.' : '';
  loading = !disconnected;
  render(false);
  if (disconnected) return;
  try {
    const current = wallet ? await identity(wallet, prompt) : { account: null, chain: 31337n };
    if (!clock.current(c.epoch)) return;
    chain = current.chain;
    c.account = current.account;
    if (!wallet && !localUrl) throw new Error('Invalid local RPC URL');
    const config = findDeployment(chain);
    c.provider = wallet
      ? new BrowserProvider(wallet, undefined, { cacheTimeout: -1 })
      : new JsonRpcProvider(rpcUrl, undefined, { cacheTimeout: -1 });
    if (!wallet && (await c.provider.getNetwork()).chainId !== chain) throw new Error('Network mismatch');
    c.system = await openSystem(c.provider, config, chain);
    if (clock.current(c.epoch)) await refresh(c);
  } catch (error) {
    if (!clock.current(c.epoch)) return;
    loading = false;
    notice = explain(error);
    render();
  }
}

async function requireCurrent(c) {
  if (!clock.current(c.epoch)) throw new Error('Stale context');
  const current = await identity(wallet);
  if (!clock.current(c.epoch) || current.account !== c.account || current.chain !== chain) {
    if (clock.current(c.epoch)) void start();
    throw new Error('Wallet changed');
  }
}

async function argumentsFor(system, c, action, fields, target) {
  const { manager, registry, provider, roles } = system;
  const [user, block, paused] = await Promise.all([profile(system, c.account), provider.getBlock('latest'), manager.paused()]);
  const time = BigInt(block.timestamp);
  if (action === 'createCampaign') {
    if (!user.creator || paused) throw new Error('Campaign creation is unavailable for this wallet right now.');
    return ['manager', campaignInput(fields, time)];
  }
  if (action === 'grantRole' || action === 'revokeRole') {
    if (!user.admin) throw new Error('This wallet needs the administrator role.');
    let address;
    try { address = getAddress(fields.target.trim()); } catch { throw new Error('Enter a valid public Ethereum address.'); }
    if (address === ZeroAddress) throw new Error('Enter a nonzero Ethereum address.');
    return ['registry', [roles.creator, address]];
  }
  if (action === 'pause' || action === 'unpause') {
    if (!user.admin || paused === (action === 'pause')) throw new Error('This pause action is no longer available.');
    return ['manager', []];
  }
  if (action === 'registerContributor') {
    if (user.contributor) throw new Error('This wallet is already registered.');
    return ['registry', []];
  }
  if (!target.id) throw new Error('Open a campaign first.');
  const [campaign, position] = await Promise.all([readCampaign(manager, target.id), manager.getContribution(target.id, c.account)]);
  if (campaign.unreadable || !campaignActions(campaign, { ...user, account: c.account, time, paused }, position).includes(action)) {
    throw new Error('This action is no longer available. Refresh the campaign and review its state.');
  }
  return ['manager', [target.id], action === 'contribute' ? etherInput(fields.amount) : 0n];
}

function confirmAction(text) {
  const dialog = byId('confirm');
  byId('confirm-text').textContent = text;
  dialog.returnValue = '';
  dialog.showModal();
  return new Promise((resolve) => dialog.addEventListener('close', () => resolve(dialog.returnValue === 'confirm'), { once: true }));
}

async function transact(action, fields = {}) {
  const c = context;
  if (!c?.ready || !c.account || c.busy) return;
  const selectedRoute = route();
  const update = (state, more = {}) => {
    if (!clock.current(c.epoch)) return;
    tx = { state, ...more };
    render();
  };
  c.busy = true;
  let writeConfig;
  let hash;
  try {
    const administrative = ['grantRole', 'revokeRole', 'pause', 'unpause'].includes(action);
    if (administrative) {
      const prompts = {
        grantRole: `Grant the creator role to ${fields.target}?`, revokeRole: `Revoke the creator role from ${fields.target}?`,
        pause: 'Pause campaign creation, contributions, payouts, refunds and rewards?', unpause: 'Resume paused campaign operations?',
      };
      if (!(await confirmAction(prompts[action]))) return;
    }
    update('Validating');
    await requireCurrent(c);
    const system = await openSystem(c.provider, findDeployment(chain), chain);
    writeConfig = await argumentsFor(system, c, action, fields, selectedRoute);
    const [contract, args, value = 0n] = writeConfig;
    const signer = await c.provider.getSigner(c.account);
    const method = system[contract].connect(signer).getFunction(action);
    await method.estimateGas(...args, { value });
    await requireCurrent(c);
    update('Awaiting signature');
    const sent = await method(...args, { value });
    hash = sent.hash;
    update('Pending', { hash });
    let receipt;
    try {
      receipt = await sent.wait();
    } catch (error) {
      if (error.code !== 'TRANSACTION_REPLACED' || error.cancelled || error.reason !== 'repriced') throw error;
      receipt = error.receipt;
      hash = receipt?.hash ?? hash;
    }
    if (receipt?.status !== 1) throw new Error('Receipt reverted');
    let campaign;
    if (action === 'createCampaign') {
      for (const log of receipt.logs) {
        if (log.address.toLowerCase() !== String(system.manager.target).toLowerCase()) continue;
        const decoded = system.manager.interface.parseLog(log);
        if (decoded?.name === 'CampaignCreated') campaign = decoded.args.campaignId;
      }
    }
    update('Confirmed', { hash, campaign, message: 'The transaction was included successfully.' });
    await refresh(c);
  } catch (error) {
    const knownValidation = !writeConfig && error.constructor === Error && !['Wallet changed', 'Stale context'].includes(error.message);
    update('Failed', { hash: error.replacement?.hash ?? hash, message: knownValidation ? error.message : explain(error) });
    if (clock.current(c.epoch) && c.system && c.ready) await refresh(c);
  } finally {
    c.busy = false;
    if (clock.current(c.epoch)) render();
  }
}

function navigate() {
  if (lastRoute !== location.hash) stack = [1n];
  lastRoute = location.hash;
  viewVersion++;
  viewData = { ...viewData, campaign: null, position: null, rows: [], next: 0n };
  render(false);
  void refresh();
}

document.addEventListener('submit', (event) => {
  const form = event.target;
  if (!form.dataset.form) return;
  event.preventDefault();
  const fields = Object.fromEntries(new FormData(form));
  const action = form.dataset.form === 'role' ? event.submitter?.value || 'grantRole' : form.dataset.form;
  void transact(action, fields);
});

document.addEventListener('click', async (event) => {
  const action = event.target.closest('[data-action]')?.dataset.action;
  if (!action) return;
  try {
    if (action === 'connect') {
      if (!wallet) { notice = 'MetaMask was not detected. Open this page in a browser with the MetaMask extension.'; render(); }
      else await start(true);
    } else if (action === 'copy') {
      await navigator.clipboard.writeText(context.account);
      notice = 'Public wallet address copied.';
      render();
    } else if (action === 'retry') await start();
    else if (action === 'switch') {
      try {
        await wallet.request({ method: 'wallet_switchEthereumChain', params: [{ chainId: '0x7a69' }] });
      } catch (error) {
        if (error.code !== 4902) throw error;
        await wallet.request({ method: 'wallet_addEthereumChain', params: [{
          chainId: '0x7a69', chainName: 'Anvil', nativeCurrency: { name: 'Ether', symbol: 'ETH', decimals: 18 }, rpcUrls: [rpcUrl],
        }] });
      }
      await start();
    } else if (action === 'next' || action === 'previous') {
      stack = pageCursor(stack, viewData.next, action);
      viewVersion++;
      viewData.next = 0n;
      render();
      await refresh();
    } else await transact(action);
  } catch (error) {
    notice = explain(error);
    render();
  }
});

window.addEventListener('hashchange', navigate);
window.addEventListener('pagehide', () => {
  clock.next();
  stopWallet?.();
  context?.stopPoll?.();
  context?.provider?.destroy();
});

async function initialize() {
  render();
  wallet = await discoverMetaMask();
  if (wallet) stopWallet = watchWallet(wallet, () => void start(), () => void start(false, true));
  await start();
}
window.addEventListener('pageshow', (event) => { if (event.persisted) void initialize(); });
void initialize();
