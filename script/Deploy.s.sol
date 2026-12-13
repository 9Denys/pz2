// SPDX-License-Identifier: MIT
pragma solidity 0.8.35;

import {Script} from "forge-std/Script.sol";
import {CreatorRegistry} from "../src/CreatorRegistry.sol";
import {RewardToken} from "../src/RewardToken.sol";
import {CampaignManager} from "../src/CampaignManager.sol";

contract Deploy is Script {
    error UnexpectedChain(uint256 expected, uint256 actual);
    error InvalidAccount();
    error InvalidConfiguration();

    /// @notice Deploys the three contracts and transfers the right to mint CFR to the manager.
    /// @param deployer Address selected by the caller's Forge wallet options.
    /// @param initialAdmin Initial administrator of the creator registry.
    /// @param expectedChainId Chain ID the caller intends to use.
    function run(address deployer, address initialAdmin, uint256 expectedChainId)
        external
        returns (CreatorRegistry registry, RewardToken token, CampaignManager manager)
    {
        if (block.chainid != expectedChainId) revert UnexpectedChain(expectedChainId, block.chainid);
        if (deployer == address(0) || initialAdmin == address(0)) revert InvalidAccount();

        vm.startBroadcast(deployer);
        registry = new CreatorRegistry(initialAdmin);
        token = new RewardToken(deployer);
        manager = new CampaignManager(address(registry), address(token));
        token.transferOwnership(address(manager));
        vm.stopBroadcast();

        if (
            token.owner() != address(manager) || token.totalSupply() != 0 || manager.paused()
                || !registry.hasRole(registry.DEFAULT_ADMIN_ROLE(), initialAdmin)
        ) revert InvalidConfiguration();
    }
}
