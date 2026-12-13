import { formatEther } from 'ethers';
import { campaignActions, progress, states } from './model.js';

export function node(tag, attrs = {}, ...children) {
  const element = document.createElement(tag);
  for (const [key, value] of Object.entries(attrs)) {
    if (value !== false && value != null) element.setAttribute(key, value === true ? '' : value);
  }
  for (const child of children.flat()) if (child != null && child !== false) element.append(child);
  return element;
}
const btn = (label, action, extra = {}) => node('button', { type: 'button', 'data-action': action, ...extra }, label);
const link = (label, href, kind) => node('a', { href, class: kind }, label);
const mono = (value) => node('span', { class: 'mono' }, value);
const eth = (value) => `${formatEther(value)} ETH`;
const stat = (label, value) => node('div', { class: 'stat' }, node('small', {}, label), node('strong', {}, value));
const date = (value) => value > 8_640_000_000_000n ? `Unix time ${value}` : new Date(Number(value) * 1000).toLocaleString();
const field = (label, name, attrs = {}) => node('label', {}, label,
  node(name === 'description' ? 'textarea' : 'input', { name, required: true, ...attrs }));
const heading = (title, caption, action) => node('div', { class: 'page-heading' },
  node('div', {}, node('h1', { id: 'page-title' }, title), caption ? node('p', {}, caption) : null), action);
const empty = (title, reason) => node('div', { class: 'empty' }, node('h2', {}, title), node('p', {}, reason));
const cardLink = (id) => `#campaign/${id}`;

function badge(c) {
  const state = states[Number(c.state)] ?? 'Unknown';
  return node('span', { class: `pill ${state.toLowerCase()}` }, state);
}

function meter(c) {
  const p = progress(c.raised, c.goal);
  const bar = node('span');
  bar.style.width = `${p.width}%`;
  return node('div', {},
    node('div', { class: 'metrics-line' }, node('strong', {}, eth(c.raised)), node('span', {}, p.label)),
    node('div', { class: 'meter', 'aria-hidden': 'true' }, bar), node('small', {}, `of ${eth(c.goal)} goal`));
}

function card(c, model, personal) {
  if (c.unreadable) return node('article', { class: 'card' }, `Campaign #${c.id}`, node('p', {}, 'The stored text could not be decoded.'));
  const due = c.state === 0n && model.time >= c.deadline;
  const position = model.positions?.get(c.id);
  return node('article', { class: 'card' },
    node('div', { class: 'card-head' }, node('small', {}, `#${c.id}`), badge(c)),
    node('a', { href: cardLink(c.id) }, node('h3', {}, c.title), node('p', { class: 'card-description' }, c.description)),
    meter(c),
    node('div', {}, node('small', {}, 'Creator'), node('div', { class: 'mono' }, c.creator)),
    node('small', {}, due ? `Awaiting finalization · ${date(c.deadline)}` : `Deadline · ${date(c.deadline)}`),
    personal ? node('div', {}, `${position?.[0] > 0n ? `Your contribution: ${eth(position[0])}. ` : ''}${
      campaignActions(c, model, position).filter((action) => ['withdrawFunds', 'claimRefund', 'claimReward'].includes(action))
        .map((action) => labels[action]).join(' · ')}`) : null,
    link('View campaign', cardLink(c.id), 'button'));
}

const labels = {
  contribute: 'Contribute', finalizeCampaign: 'Finalize campaign', withdrawFunds: 'Withdraw funds',
  claimRefund: 'Claim refund', claimReward: 'Claim reward',
};

function pages(m) {
  return node('div', { class: 'pager' },
    btn('Previous', 'previous', { disabled: m.depth === 1 }),
    node('small', {}, `Page ${m.depth}`), btn('Next', 'next', { disabled: !m.next }));
}

function collection(m, personal) {
  const rows = personal
    ? m.rows.filter((c) => !c.unreadable && (c.creator.toLowerCase() === m.account.toLowerCase() || m.positions.get(c.id)?.[0] > 0n))
    : m.rows;
  return [
    node('div', { class: 'list-heading' }, node('h2', {}, personal ? 'Your campaigns and contributions' : 'Campaign directory'),
      node('span', {}, `Page ${m.depth}`)),
    rows.length ? node('div', { class: 'cards' }, rows.map((c) => card(c, m, personal)))
      : empty(personal ? 'No activity on this page' : 'No campaigns yet',
        personal ? 'Continue to the next page to check other campaigns.' : 'Campaigns created on this network will appear here.'),
    pages(m),
  ];
}

function detail(m) {
  const c = m.campaign;
  if (!c || c.unreadable) return [heading('Campaign details', 'Open a campaign from the directory.'), empty('Campaign unavailable', 'The campaign could not be read.')];
  const allowed = campaignActions(c, m, m.position);
  const buttons = allowed.filter((key) => key !== 'contribute').map((key) => btn(labels[key], key, { class: 'primary', disabled: m.busy }));
  return [heading(c.title, `Campaign #${c.id}`, link('All campaigns', '#campaigns', 'button')),
    node('div', { class: 'panel' }, node('div', { class: 'card-head' }, node('h2', {}, 'Campaign details'), badge(c)),
      node('p', { class: 'detail-description' }, c.description), meter(c),
      node('div', { class: 'details' }, stat('Creator', mono(c.creator)), stat('Deadline', date(c.deadline)),
        stat('Your contribution', m.position ? eth(m.position[0]) : 'Connect a wallet')),
      c.state === 0n && m.time >= c.deadline ? node('p', {}, 'Awaiting finalization. Any connected account can finalize.') : null),
    node('div', { class: 'panel' }, node('h2', {}, 'Campaign actions'),
      node('p', {}, !m.account ? 'Connect MetaMask to continue.' : m.paused ? 'The manager is paused. Finalization is still available when due.'
        : c.state === 0n && !m.contributor && m.time < c.deadline ? 'Register to contribute before the deadline.'
        : !allowed.length ? 'This account has no available action for the current campaign state.' : ''),
      node('div', { class: 'actions' }, buttons,
        m.account && !m.contributor ? btn('Register as contributor', 'registerContributor', { disabled: m.busy }) : null),
      allowed.includes('contribute') ? node('form', { class: 'inline-form', 'data-form': 'contribute' },
        field('Amount in ETH', 'amount', { inputmode: 'decimal', placeholder: '0.05' }),
        node('button', { class: 'primary', disabled: m.busy }, 'Contribute')) : null)];
}

function create(m) {
  const caption = 'Set a funding goal and deadline for a new campaign.';
  const reason = !m.account ? 'Connect MetaMask first.' : !m.creator ? 'Ask an administrator for the creator role.'
    : m.paused ? 'Campaign creation is paused.' : null;
  return [heading('Create campaign', caption), node('div', { class: 'panel' },
    reason ? node('p', {}, reason) : node('form', { class: 'fields', 'data-form': 'createCampaign' },
      field('Campaign title', 'title', { placeholder: 'Up to 80 UTF-8 bytes' }),
      field('Description', 'description', { placeholder: 'Up to 512 UTF-8 bytes' }),
      field('Funding goal in ETH', 'goal', { inputmode: 'decimal', placeholder: '0.10' }),
      field(`Deadline (${Intl.DateTimeFormat().resolvedOptions().timeZone})`, 'deadline', { type: 'datetime-local' }),
      node('div', {}, node('button', { class: 'primary', disabled: m.busy }, 'Create campaign'))))];
}

function admin(m) {
  return [heading('Admin', 'Manage creator permissions and campaign availability.'),
    !m.admin ? empty('Admin access required', 'Connect an account with the administrator role.') : [
      node('div', { class: 'panel' }, node('h2', {}, 'Creator access'),
        node('p', {}, 'Enter the public Ethereum address of the creator.'),
        node('form', { class: 'inline-form', 'data-form': 'role' },
          field('Public Ethereum address', 'target', { placeholder: '0x…', spellcheck: 'false' }),
          node('button', { value: 'grantRole', class: 'primary', disabled: m.busy }, 'Grant creator'),
          node('button', { value: 'revokeRole', disabled: m.busy }, 'Revoke creator'))),
      node('div', { class: 'panel' }, node('h2', {}, 'Emergency pause'),
        node('p', {}, m.paused ? 'Paused · Reading and finalization remain available.' : 'Running · Campaign operations are available.'),
        btn(m.paused ? 'Resume operations' : 'Pause operations', m.paused ? 'unpause' : 'pause', { disabled: m.busy }))]];
}

export function renderView(root, m) {
  const titles = { campaigns: 'Campaigns', activity: 'My Activity', campaign: 'Campaign details', create: 'Create campaign', admin: 'Admin' };
  if (!m.ready && m.route !== 'admin') {
    root.replaceChildren(heading(titles[m.route], m.route === 'campaigns' ? 'Explore campaigns and follow their funding progress.' : ''),
      empty(m.loading ? 'Loading campaigns…' : 'Network unavailable', m.loading ? 'Reading the current deployment.' : 'Check the network status above and retry.'));
    return;
  }
  if (m.route === 'campaign') root.replaceChildren(...detail(m));
  else if (m.route === 'create') root.replaceChildren(...create(m));
  else if (m.route === 'admin') root.replaceChildren(...admin(m).flat());
  else if (m.route === 'activity') {
    root.replaceChildren(heading('My Activity', 'Your balances and current claimable positions.'),
      ...(m.account ? [
        node('div', { class: 'stats' }, stat('ETH balance', mono(eth(m.eth))), stat('CFR balance', mono(`${formatEther(m.cfr)} CFR`)),
          stat('Roles', [m.admin && 'Administrator', m.creator && 'Creator', m.contributor && 'Contributor'].filter(Boolean).join(', ') || 'None')),
        node('div', { class: 'notice' }, 'Results reflect this campaign page and current on-chain positions. Refunded contributions no longer appear.',
          !m.contributor ? btn('Register as contributor', 'registerContributor', { disabled: m.busy }) : null),
        ...collection(m, true),
      ] : [empty('Connect your wallet', 'Your balances and activity will appear after you connect MetaMask.')]));
  } else {
    root.replaceChildren(heading('Campaigns', 'Explore campaigns and follow their funding progress.',
      link('Create campaign', '#create', 'button primary')), ...collection(m, false));
  }
}
