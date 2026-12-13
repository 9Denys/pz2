import { Interface } from 'ethers';
import abi from './abi.json' with { type: 'json' };

const interfaces = Object.values(abi).map((entry) => new Interface(entry));
const errors = {
  CreatorRoleRequired: 'This wallet needs the creator role.',
  ContributorRoleRequired: 'Register as a contributor before sending ETH.',
  CampaignNotFound: 'This campaign does not exist on the current deployment.',
  InvalidCampaignState: 'This action is unavailable in the current campaign state.',
  InvalidTitleLength: 'Use 1–80 UTF-8 bytes for the title.',
  InvalidDescriptionLength: 'Use 1–512 UTF-8 bytes for the description.',
  InvalidGoal: 'The funding goal must be positive.',
  InvalidDeadline: 'The deadline must be after the current block time.',
  DeadlineReached: 'The campaign deadline has passed.',
  DeadlineNotReached: 'Finalization opens when the block time reaches the deadline.',
  ZeroContribution: 'The contribution must be positive.',
  NotCampaignCreator: 'Only the recorded campaign creator can withdraw.',
  NoContribution: 'This wallet has no remaining contribution for this claim.',
  RewardAlreadyClaimed: 'This wallet has already received the reward.',
  EtherTransferFailed: 'The receiving account rejected ETH. The funds remain in the contract.',
  InvalidPageStart: 'Campaign pages start at ID 1 or later.',
  InvalidPageSize: 'The page size must be between 1 and 20.',
  NotAdmin: 'This wallet needs the administrator role.',
  EnforcedPause: 'Campaign writes are paused. Reading and finalization remain available.',
  ExpectedPause: 'The campaign manager is already running.',
  ReentrancyGuardReentrantCall: 'The payment is already being processed.',
  AccessControlUnauthorizedAccount: 'This wallet does not have permission for that role change.',
  AccessControlBadConfirmation: 'The role confirmation account does not match.',
  OwnableUnauthorizedAccount: 'The token owner does not authorize this operation.',
  OwnableInvalidOwner: 'The token owner address is invalid.',
  InvalidAdmin: 'The administrator address is invalid.',
  InvalidDependency: 'A deployment dependency is missing.',
  DuplicateDependencies: 'The deployment uses duplicate dependencies.',
  ERC20InsufficientBalance: 'The CFR balance is too low.',
  ERC20InsufficientAllowance: 'The CFR allowance is too low.',
  ERC20InvalidReceiver: 'This address cannot receive CFR.',
  ERC20InvalidSender: 'The CFR sender address is invalid.',
  ERC20InvalidApprover: 'The CFR approval account is invalid.',
  ERC20InvalidSpender: 'The CFR spender address is invalid.',
};

export function explain(error) {
  const info = error?.info?.error;
  if ([4001, 'ACTION_REJECTED'].includes(error?.code) || info?.code === 4001) return 'You declined the wallet request.';
  if (error?.code === 'INSUFFICIENT_FUNDS' || /insufficient funds/i.test(info?.message ?? '')) {
    return 'This wallet does not have enough ETH for the amount and network fee.';
  }
  if (error?.code === 'TRANSACTION_REPLACED') return 'The wallet cancelled or replaced this transaction.';
  for (const candidate of [error?.data, error?.data?.data, info?.data, info?.data?.data, error?.error?.data]) {
    if (typeof candidate !== 'string' || !candidate.startsWith('0x')) continue;
    for (const iface of interfaces) {
      try {
        const parsed = iface.parseError(candidate);
        if (parsed && errors[parsed.name]) return errors[parsed.name];
      } catch { /* Try the next contract interface. */ }
    }
  }
  if (['NETWORK_ERROR', 'SERVER_ERROR', 'TIMEOUT', 'OFFCHAIN_FAULT', 4900, 4901].includes(error?.code)) {
    return 'The network RPC is unavailable. Check the node and retry.';
  }
  if (error?.code === 'CALL_EXCEPTION') return 'The contract rejected this action. Refresh the campaign and review its state.';
  if (error?.code === 'UNPREDICTABLE_GAS_LIMIT') return 'The wallet could not estimate the fee. Refresh the state and retry.';
  if (error?.name === 'ConfigurationError') return error.message;
  return 'The request could not be completed. Check the current network and try again.';
}
