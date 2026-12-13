// SPDX-License-Identifier: MIT
pragma solidity 0.8.35;

import {Test} from "forge-std/Test.sol";
import {CreatorRegistry} from "../../src/CreatorRegistry.sol";
import {RewardToken} from "../../src/RewardToken.sol";
import {CampaignManager as Manager} from "../../src/CampaignManager.sol";

abstract contract CrowdfundingFixture is Test {
    CreatorRegistry internal registry;
    RewardToken internal token;
    Manager internal manager;
    address internal constant ADMIN = address(0xA000);
    address[2] internal authors = [address(0xA001), address(0xA002)];
    address[3] internal donors = [address(0xB001), address(0xB002), address(0xB003)];
    uint256 internal constant FUNDS = 1_000 ether;

    function deploySystem() internal {
        vm.warp(1_000);
        registry = new CreatorRegistry(ADMIN);
        token = new RewardToken(ADMIN);
        manager = new Manager(address(registry), address(token));
        vm.startPrank(ADMIN);
        token.transferOwnership(address(manager));
        for (uint256 i; i < authors.length; ++i) registry.grantRole(registry.CREATOR_ROLE(), authors[i]);
        vm.stopPrank();
        for (uint256 i; i < donors.length; ++i) {
            vm.deal(donors[i], FUNDS);
            vm.prank(donors[i]);
            registry.registerContributor();
        }
    }

    function createAs(address author, uint256 goal, uint64 end) internal returns (uint256) {
        vm.prank(author);
        return manager.createCampaign("Library", "Books", goal, end);
    }

    function deposit(uint256 id, address donor, uint256 amount) internal {
        vm.prank(donor);
        manager.contribute{value: amount}(id);
    }
}
