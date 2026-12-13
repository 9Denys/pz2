import { parseEther } from 'ethers';

export const UINT256_MAX = (1n << 256n) - 1n;
export const PAGE = 6n;
export const states = ['Active', 'Successful', 'Failed', 'Paid'];

export function etherInput(value) {
  const input = value.trim();
  if (!/^\d+(\.\d{1,18})?$/.test(input) || input.length > 97) {
    throw new Error('Enter an ETH amount with up to 18 decimal places.');
  }
  const wei = parseEther(input);
  if (wei <= 0n || wei > UINT256_MAX) throw new Error('Enter a positive ETH amount within the allowed range.');
  return wei;
}

export function campaignInput(fields, blockTime) {
  const title = fields.title.trim();
  const description = fields.description.trim();
  for (const [label, value, max] of [['Title', title, 80], ['Description', description, 512]]) {
    if (!value || new TextEncoder().encode(value).length > max) throw new Error(`${label} must contain 1–${max} UTF-8 bytes.`);
  }
  const ms = new Date(fields.deadline).getTime();
  if (!Number.isFinite(ms) || ms <= 0) throw new Error('Enter a valid deadline in your local time zone.');
  const deadline = BigInt(Math.floor(ms / 1000));
  if (deadline <= blockTime || deadline >= (1n << 64n)) throw new Error('Choose a deadline after the latest block time.');
  return [title, description, etherInput(fields.goal), deadline];
}

export function progress(raised, goal) {
  const scaled = goal ? raised * 10_000n / goal : 0n;
  return {
    label: `${scaled / 100n}${scaled % 100n ? '.' + String(scaled % 100n).padStart(2, '0').replace(/0$/, '') : ''}%`,
    width: Number(scaled > 10_000n ? 10_000n : scaled) / 100,
  };
}

export function campaignActions(c, { account, contributor, paused, time }, position = [0n, false]) {
  if (!account) return [];
  const [amount, claimed] = position;
  const active = c.state === 0n;
  const actions = [];
  if (active && c.deadline <= time) actions.push('finalizeCampaign');
  if (paused) return actions;
  if (active && c.deadline > time && contributor) actions.push('contribute');
  if (c.state === 1n && account.toLowerCase() === c.creator.toLowerCase()) actions.push('withdrawFunds');
  if (c.state === 2n && amount > 0n) actions.push('claimRefund');
  if ((c.state === 1n || c.state === 3n) && amount > 0n && !claimed) actions.push('claimReward');
  return actions;
}

export function pageCursor(stack, next, direction) {
  if (direction === 'next' && next > 0n) return [...stack, next];
  if (direction === 'previous' && stack.length > 1) return stack.slice(0, -1);
  return stack;
}
