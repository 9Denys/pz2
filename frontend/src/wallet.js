import { getAddress } from 'ethers';

export function discoverMetaMask(target = window) {
  return new Promise((resolve) => {
    const announced = new Set();
    function announce(event) {
      if (event.detail?.info?.rdns === 'io.metamask') announced.add(event.detail.provider);
    }
    target.addEventListener('eip6963:announceProvider', announce);
    target.dispatchEvent(new Event('eip6963:requestProvider'));
    setTimeout(() => {
      target.removeEventListener('eip6963:announceProvider', announce);
      const injected = target.ethereum;
      const options = announced.size
        ? [...announced]
        : [...new Set((injected?.providers ?? [injected]).filter((p) => p?.isMetaMask))];
      resolve(options.length === 1 ? options[0] : null);
    }, 180);
  });
}

export async function identity(wallet, prompt = false) {
  const accounts = await wallet.request({ method: prompt ? 'eth_requestAccounts' : 'eth_accounts' });
  const chain = await wallet.request({ method: 'eth_chainId' });
  return { account: accounts.length ? getAddress(accounts[0]) : null, chain: BigInt(chain) };
}

export function sessionClock() {
  let version = 0;
  return {
    next: () => ++version,
    current: (value) => value === version,
  };
}

export function watchWallet(wallet, refresh, disconnect) {
  const listeners = { accountsChanged: refresh, chainChanged: refresh, disconnect };
  for (const [event, fn] of Object.entries(listeners)) wallet.on(event, fn);
  return () => {
    for (const [event, fn] of Object.entries(listeners)) wallet.removeListener(event, fn);
  };
}
