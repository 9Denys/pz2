import { Contract, getAddress, id, ZeroAddress } from 'ethers';
import abi from './abi.json' with { type: 'json' };

export class ConfigurationError extends Error {
  name = 'ConfigurationError';
}

export const networkName = (chain) => ({ 31337: 'Anvil', 11155111: 'Sepolia' })[String(chain)] ?? 'Unsupported network';

export function deployedAddresses(config, chain) {
  if (chain !== 31337n && chain !== 11155111n) throw new ConfigurationError('Select Anvil or Sepolia in MetaMask.');
  if (!config) throw new ConfigurationError(`No deployment is configured for ${networkName(chain)}.`);
  let addresses;
  try {
    addresses = ['CreatorRegistry', 'RewardToken', 'CampaignManager'].map((name) => getAddress(config.contracts[name]));
    if (BigInt(config.chainId) !== chain || new Set(addresses).size !== 3 || addresses.includes(ZeroAddress)) throw new Error();
  } catch {
    throw new ConfigurationError('The deployment configuration has invalid addresses or chain ID.');
  }
  return addresses;
}

export async function openSystem(provider, config, chain) {
  const addresses = deployedAddresses(config, chain);
  const code = await Promise.all(addresses.map((address) => provider.getCode(address)));
  if (code.some((value) => value === '0x')) throw new ConfigurationError('Contracts are absent on this node. Redeploy and reload the app.');
  const [registry, token, manager] = Object.keys(abi).map((name) =>
    new Contract(config.contracts[name], abi[name], provider));
  let roles;
  try {
    const [owner, symbol, decimals, admin, creator, contributor] = await Promise.all([
      token.owner(), token.symbol(), token.decimals(), registry.DEFAULT_ADMIN_ROLE(),
      registry.CREATOR_ROLE(), registry.CONTRIBUTOR_ROLE(), manager.paused(), manager.getCampaigns(1n, 1n),
    ]);
    if (getAddress(owner) !== addresses[2] || symbol !== 'CFR' || decimals !== 18n
        || admin !== '0x' + '0'.repeat(64) || creator !== id('CREATOR_ROLE') || contributor !== id('CONTRIBUTOR_ROLE')) {
      throw new Error();
    }
    roles = { admin, creator, contributor };
  } catch (error) {
    if (['NETWORK_ERROR', 'SERVER_ERROR', 'TIMEOUT'].includes(error?.code)) throw error;
    throw new ConfigurationError('Contract types or token ownership do not match this deployment. Redeploy and reload.');
  }
  return { provider, registry, token, manager, roles, addresses };
}

export async function profile(system, account) {
  if (!account) return {};
  const { provider, registry, token, roles } = system;
  const [eth, cfr, admin, creator, contributor] = await Promise.all([
    provider.getBalance(account), token.balanceOf(account), registry.hasRole(roles.admin, account),
    registry.hasRole(roles.creator, account), registry.hasRole(roles.contributor, account),
  ]);
  return { eth, cfr, admin, creator, contributor };
}

function campaign(row, id) {
  try {
    const { title, description, creator, goal, raised, deadline, state } = row;
    return { id, title, description, creator, goal, raised, deadline, state };
  } catch {
    return { id, unreadable: true };
  }
}

export async function readPage(manager, start, limit) {
  const [rows, next] = await manager.getCampaigns(start, limit);
  return { rows: rows.map((row, offset) => campaign(row, start + BigInt(offset))), next };
}

export async function readCampaign(manager, id) {
  return campaign(await manager.getCampaign(id), id);
}

const events = [
  'CampaignCreated', 'ContributionAdded', 'CampaignFinalized', 'FundsWithdrawn', 'RefundClaimed',
  'RewardClaimed', 'Paused', 'Unpaused', 'RoleGranted', 'RoleRevoked', 'Transfer',
];

// Poll transaction logs by block so wallet RPCs without eth_subscribe still deliver external events.
export function watchSystem(system, start, notify, onError, interval = 1800) {
  const contracts = [system.registry, system.token, system.manager];
  const topics = events.flatMap((name) => contracts.flatMap((c) => {
    const fragment = c.interface.getEvent(name);
    return fragment ? [fragment.topicHash] : [];
  }));
  let cursor = start;
  let running = false;
  let stopped = false;
  async function tick() {
    if (stopped || running) return;
    running = true;
    try {
      const block = await system.provider.getBlock('latest');
      if (!block || stopped) return;
      if (block.number < cursor) {
        notify({ reset: true });
        return;
      }
      if (block.number > cursor) {
        const to = Math.min(cursor + 2000, block.number);
        const logs = await system.provider.getLogs({ address: system.addresses, topics: [topics], fromBlock: cursor + 1, toBlock: to });
        if (stopped) return;
        cursor = to;
        notify({ block, changed: logs.length > 0 });
      }
    } catch (error) {
      if (!stopped) onError(error);
    } finally {
      running = false;
    }
  }
  const timer = setInterval(tick, interval);
  return () => { stopped = true; clearInterval(timer); };
}
