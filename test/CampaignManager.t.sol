// SPDX-License-Identifier: MIT
pragma solidity 0.8.35;

import {Test} from "forge-std/Test.sol";
import {Ownable} from "@openzeppelin/contracts/access/Ownable.sol";
import {Pausable} from "@openzeppelin/contracts/utils/Pausable.sol";
import {CreatorRegistry} from "../src/CreatorRegistry.sol";
import {RewardToken} from "../src/RewardToken.sol";
import {CampaignManager as Manager} from "../src/CampaignManager.sol";

// Без payable-приймача контракт відхиляє ETH.
contract RejectEther {}

contract CampaignManagerTest is Test {
    CreatorRegistry internal registry;
    RewardToken internal token;
    Manager internal manager;
    address internal admin = makeAddr("admin");
    address internal author = makeAddr("author");
    address internal alice = makeAddr("alice");
    address internal bob = makeAddr("bob");
    address internal outsider = makeAddr("outsider");
    uint64 internal constant END = 1000;
    Manager.CampaignState internal constant ACTIVE = Manager.CampaignState.Active;
    Manager.CampaignState internal constant SUCCESS = Manager.CampaignState.Successful;
    Manager.CampaignState internal constant FAILED = Manager.CampaignState.Failed;
    Manager.CampaignState internal constant PAID = Manager.CampaignState.Paid;

    function setUp() public {
        vm.warp(100);
        registry = new CreatorRegistry(admin);
        token = new RewardToken(admin);
        manager = new Manager(address(registry), address(token));
        vm.startPrank(admin);
        token.transferOwnership(address(manager));
        registry.grantRole(registry.CREATOR_ROLE(), author);
        vm.stopPrank();
        register(alice);
        register(bob);
    }

    function register(address who) internal {
        vm.deal(who, 1 ether);
        vm.prank(who);
        registry.registerContributor();
    }

    function create(uint256 goal, uint64 end) internal returns (uint256) {
        vm.prank(author);
        return manager.createCampaign("Library", "Books", goal, end);
    }

    function fund(uint256 id, address who, uint256 amount) internal {
        vm.prank(who);
        manager.contribute{value: amount}(id);
    }

    function checkContribution(uint256 id, address who, uint256 expected, bool claimed) internal view {
        (uint256 actual, bool flag) = manager.getContribution(id, who);
        assertEq(actual, expected);
        assertEq(flag, claimed);
    }

    function expectStateError(uint256 id, Manager.CampaignState state) internal {
        vm.expectRevert(abi.encodeWithSelector(Manager.InvalidCampaignState.selector, id, state));
    }

    function revoke(bytes32 role, address who) internal {
        vm.prank(admin);
        registry.revokeRole(role, who);
    }

    function testInitialConfigurationAndMintAuthority() public {
        assertEq(token.owner(), address(manager));
        assertEq(token.totalSupply(), 0);
        assertFalse(manager.paused());
        vm.expectRevert(abi.encodeWithSelector(Ownable.OwnableUnauthorizedAccount.selector, admin));
        vm.prank(admin);
        token.mint(admin, 1);
    }

    function testRejectsInvalidDependencies() public {
        vm.expectRevert(abi.encodeWithSelector(Manager.InvalidDependency.selector, address(0)));
        new Manager(address(0), address(token));
        vm.expectRevert(abi.encodeWithSelector(Manager.InvalidDependency.selector, outsider));
        new Manager(outsider, address(token));
        vm.expectRevert(abi.encodeWithSelector(Manager.InvalidDependency.selector, address(0)));
        new Manager(address(registry), address(0));
        vm.expectRevert(abi.encodeWithSelector(Manager.InvalidDependency.selector, outsider));
        new Manager(address(registry), outsider);
        vm.expectRevert(abi.encodeWithSelector(Manager.DuplicateDependencies.selector, address(token)));
        new Manager(address(token), address(token));
    }

    function testCreationStoresFieldsAndSequentialIds() public {
        vm.expectEmit(address(manager));
        emit Manager.CampaignCreated(1, author, 10, END);
        uint256 id = create(10, END);
        assertEq(id, 1);
        assertEq(create(20, END + 1), 2);
        Manager.Campaign memory c = manager.getCampaign(id);
        assertEq(c.creator, author);
        assertEq(c.title, "Library");
        assertEq(c.description, "Books");
        assertEq(c.goal, 10);
        assertEq(c.deadline, END);
        assertEq(c.raised, 0);
        assertTrue(c.state == ACTIVE);
        checkContribution(id, alice, 0, false);
    }

    function testCreationRequiresCurrentRole() public {
        revoke(registry.CREATOR_ROLE(), author);
        vm.expectRevert(abi.encodeWithSelector(Manager.CreatorRoleRequired.selector, author));
        create(10, END);
    }

    function testMetadataByteBoundaries() public {
        vm.startPrank(author);
        vm.expectRevert(abi.encodeWithSelector(Manager.InvalidTitleLength.selector, 0));
        manager.createCampaign("", "b", 1, END);
        string memory maxTitle = string(new bytes(80));
        string memory maxDescription = string(new bytes(512));
        vm.expectRevert(abi.encodeWithSelector(Manager.InvalidTitleLength.selector, 82));
        manager.createCampaign(string.concat(maxTitle, unicode"ї"), "b", 1, END);
        vm.expectRevert(abi.encodeWithSelector(Manager.InvalidDescriptionLength.selector, 0));
        manager.createCampaign("a", "", 1, END);
        vm.expectRevert(abi.encodeWithSelector(Manager.InvalidDescriptionLength.selector, 513));
        manager.createCampaign("a", string.concat(maxDescription, "x"), 1, END);
        assertEq(manager.createCampaign(maxTitle, maxDescription, 1, END), 1);
        assertEq(manager.createCampaign("a", "b", 1, END), 2);
        vm.stopPrank();
    }

    function testGoalAndDeadlineBoundaries() public {
        vm.expectRevert(Manager.InvalidGoal.selector);
        create(0, END);
        vm.expectRevert(abi.encodeWithSelector(Manager.InvalidDeadline.selector, 99, 100));
        create(1, 99);
        vm.expectRevert(abi.encodeWithSelector(Manager.InvalidDeadline.selector, 100, 100));
        create(1, 100);
        assertEq(create(1, 101), 1);
    }

    function testContributionRequiresRoleAndPositiveAmount() public {
        uint256 id = create(1, END);
        vm.deal(outsider, 1);
        vm.expectRevert(abi.encodeWithSelector(Manager.ContributorRoleRequired.selector, outsider));
        fund(id, outsider, 1);
        vm.expectRevert(Manager.ZeroContribution.selector);
        fund(id, alice, 0);
        assertEq(manager.getCampaign(id).raised, 0);
        assertEq(address(manager).balance, 0);
    }

    function testUnknownIdsCannotExposeOrChangeDefaultMapping() public {
        bytes memory err = abi.encodeWithSelector(Manager.CampaignNotFound.selector, 0);
        vm.expectRevert(err);
        manager.getCampaign(0);
        vm.expectRevert(err);
        manager.getContribution(0, alice);
        vm.expectRevert(err);
        manager.finalizeCampaign(0);
        vm.expectRevert(err);
        manager.claimRefund(0);
        vm.expectRevert(err);
        manager.claimReward(0);
        vm.expectRevert(err);
        manager.withdrawFunds(0);
        vm.expectRevert(abi.encodeWithSelector(Manager.CampaignNotFound.selector, 1));
        fund(1, alice, 1);
    }

    function testExactDeadlineAndExactGoal() public {
        uint256 id = create(2, END);
        vm.warp(END - 1);
        vm.expectRevert(abi.encodeWithSelector(Manager.DeadlineNotReached.selector, id, END));
        manager.finalizeCampaign(id);
        fund(id, alice, 2);
        vm.warp(END);
        vm.expectRevert(abi.encodeWithSelector(Manager.DeadlineReached.selector, id, END));
        fund(id, bob, 1);
        assertTrue(manager.getCampaign(id).state == ACTIVE);
        vm.prank(outsider);
        manager.finalizeCampaign(id);
        assertTrue(manager.getCampaign(id).state == SUCCESS);
        expectStateError(id, SUCCESS);
        fund(id, bob, 1);
        expectStateError(id, SUCCESS);
        manager.finalizeCampaign(id);
    }

    function testExpiredEmptyCampaign() public {
        uint256 id = create(1, END);
        vm.warp(END + 1);
        vm.expectRevert(abi.encodeWithSelector(Manager.DeadlineReached.selector, id, END));
        fund(id, alice, 1);
        manager.finalizeCampaign(id);
        assertTrue(manager.getCampaign(id).state == FAILED);
        expectStateError(id, FAILED);
        manager.finalizeCampaign(id);
    }

    function testSuccessfulCampaignEndToEnd() public {
        uint256 id = create(0.1 ether, END);
        fund(id, alice, 0.1 ether);
        vm.expectEmit(address(manager));
        emit Manager.ContributionAdded(id, bob, 0.05 ether, 0.15 ether);
        fund(id, bob, 0.05 ether);
        revoke(registry.CREATOR_ROLE(), author);
        revoke(registry.CONTRIBUTOR_ROLE(), alice);
        vm.warp(END);
        vm.expectEmit(address(manager));
        emit Manager.CampaignFinalized(id, SUCCESS, 0.15 ether);
        vm.prank(outsider);
        manager.finalizeCampaign(id);
        assertEq(address(manager).balance, 0.15 ether);
        assertEq(token.totalSupply(), 0);
        vm.expectEmit(address(manager));
        emit Manager.RewardClaimed(id, alice, 0.1 ether);
        vm.prank(alice);
        manager.claimReward(id);
        assertEq(address(manager).balance, 0.15 ether);
        vm.expectEmit(address(manager));
        emit Manager.FundsWithdrawn(id, author, 0.15 ether);
        vm.prank(author);
        manager.withdrawFunds(id);
        assertTrue(manager.getCampaign(id).state == PAID);
        assertEq(author.balance, 0.15 ether);
        assertEq(address(manager).balance, 0);
        vm.prank(bob);
        manager.claimReward(id);
        assertEq(token.balanceOf(alice), 0.1 ether);
        assertEq(token.balanceOf(bob), 0.05 ether);
        assertEq(token.totalSupply(), 0.15 ether);
        assertEq(alice.balance, 0.9 ether);
        assertEq(bob.balance, 0.95 ether);
        checkContribution(id, alice, 0.1 ether, true);
        checkContribution(id, bob, 0.05 ether, true);
        expectStateError(id, PAID);
        vm.prank(author);
        manager.withdrawFunds(id);
        vm.expectRevert(abi.encodeWithSelector(Manager.RewardAlreadyClaimed.selector, id, alice));
        vm.prank(alice);
        manager.claimReward(id);
        assertEq(token.totalSupply(), 0.15 ether);
    }

    function testRewardAggregatesDepositsAndRollsBackOnMintFailure() public {
        RewardToken fresh = new RewardToken(admin);
        manager = new Manager(address(registry), address(fresh));
        uint256 id = create(1, END);
        fund(id, alice, 2);
        fund(id, alice, 5);
        vm.warp(END);
        manager.finalizeCampaign(id);
        vm.expectRevert(abi.encodeWithSelector(Ownable.OwnableUnauthorizedAccount.selector, address(manager)));
        vm.prank(alice);
        manager.claimReward(id);
        checkContribution(id, alice, 7, false);
        assertEq(fresh.totalSupply(), 0);
        vm.prank(admin);
        fresh.transferOwnership(address(manager));
        vm.prank(alice);
        manager.claimReward(id);
        assertEq(fresh.balanceOf(alice), 7);
        checkContribution(id, alice, 7, true);
    }

    function testUnderfundedCampaignEndToEnd() public {
        uint256 id = create(0.1 ether, END);
        fund(id, alice, 0.03 ether);
        fund(id, bob, 0.01 ether);
        revoke(registry.CONTRIBUTOR_ROLE(), alice);
        vm.warp(END);
        manager.finalizeCampaign(id);
        assertTrue(manager.getCampaign(id).state == FAILED);
        expectStateError(id, FAILED);
        vm.prank(author);
        manager.withdrawFunds(id);
        expectStateError(id, FAILED);
        vm.prank(alice);
        manager.claimReward(id);
        vm.expectEmit(address(manager));
        emit Manager.RefundClaimed(id, alice, 0.03 ether);
        vm.prank(alice);
        manager.claimRefund(id);
        checkContribution(id, alice, 0, false);
        checkContribution(id, bob, 0.01 ether, false);
        assertEq(address(manager).balance, 0.01 ether);
        vm.prank(bob);
        manager.claimRefund(id);
        vm.expectRevert(abi.encodeWithSelector(Manager.NoContribution.selector, id, alice));
        vm.prank(alice);
        manager.claimRefund(id);
        assertEq(manager.getCampaign(id).raised, 0.04 ether);
        assertTrue(manager.getCampaign(id).state == FAILED);
        assertEq(alice.balance, 1 ether);
        assertEq(bob.balance, 1 ether);
        assertEq(author.balance, 0);
        assertEq(address(manager).balance, 0);
        assertEq(token.totalSupply(), 0);
    }

    function testIsolationAndUnaccountedEther() public {
        uint256 success = create(10, END);
        uint256 failure = create(20, END);
        uint256 active = create(30, END + 10);
        fund(success, alice, 11);
        fund(failure, alice, 5);
        fund(active, bob, 7);
        vm.deal(address(manager), address(manager).balance + 3);
        vm.warp(END);
        manager.finalizeCampaign(success);
        manager.finalizeCampaign(failure);
        vm.prank(author);
        manager.withdrawFunds(success);
        assertEq(author.balance, 11);
        assertEq(address(manager).balance, 15);
        checkContribution(failure, alice, 5, false);
        vm.prank(alice);
        manager.claimRefund(failure);
        assertEq(address(manager).balance, 10);
        assertTrue(manager.getCampaign(active).state == ACTIVE);
        assertEq(manager.getCampaign(active).raised, 7);
        checkContribution(active, bob, 7, false);
        checkContribution(success, alice, 11, false);
        assertEq(alice.balance, 1 ether - 11);
        assertEq(bob.balance, 1 ether - 7);
        assertEq(token.totalSupply(), 0);
    }

    function testRestrictionsAcrossStatesAndWrongClaimants() public {
        uint256 id = create(1, END);
        fund(id, alice, 1);
        expectStateError(id, ACTIVE);
        vm.prank(author);
        manager.withdrawFunds(id);
        expectStateError(id, ACTIVE);
        manager.claimRefund(id);
        expectStateError(id, ACTIVE);
        manager.claimReward(id);
        vm.warp(END);
        manager.finalizeCampaign(id);
        vm.expectRevert(abi.encodeWithSelector(Manager.NotCampaignCreator.selector, id, admin));
        vm.prank(admin);
        manager.withdrawFunds(id);
        vm.expectRevert(abi.encodeWithSelector(Manager.NoContribution.selector, id, bob));
        vm.prank(bob);
        manager.claimReward(id);
        expectStateError(id, SUCCESS);
        vm.prank(alice);
        manager.claimRefund(id);
        vm.prank(author);
        manager.withdrawFunds(id);
        expectStateError(id, PAID);
        vm.prank(alice);
        manager.claimRefund(id);
    }

    function testRejectingAuthorLeavesPayoutIntact() public {
        address rejecting = address(new RejectEther());
        bytes32 role = registry.CREATOR_ROLE();
        vm.prank(admin);
        registry.grantRole(role, rejecting);
        vm.prank(rejecting);
        uint256 id = manager.createCampaign("a", "b", 1, END);
        fund(id, alice, 2);
        vm.warp(END);
        manager.finalizeCampaign(id);
        vm.expectRevert(abi.encodeWithSelector(Manager.EtherTransferFailed.selector, rejecting, 2));
        vm.prank(rejecting);
        manager.withdrawFunds(id);
        assertTrue(manager.getCampaign(id).state == SUCCESS);
        assertEq(manager.getCampaign(id).raised, 2);
        assertEq(address(manager).balance, 2);
    }

    function testRejectingContributorCannotBlockOtherRefunds() public {
        address rejecting = address(new RejectEther());
        register(rejecting);
        uint256 id = create(10, END);
        fund(id, rejecting, 3);
        fund(id, alice, 4);
        vm.warp(END);
        manager.finalizeCampaign(id);
        vm.expectRevert(abi.encodeWithSelector(Manager.EtherTransferFailed.selector, rejecting, 3));
        vm.prank(rejecting);
        manager.claimRefund(id);
        checkContribution(id, rejecting, 3, false);
        assertEq(address(manager).balance, 7);
        vm.prank(alice);
        manager.claimRefund(id);
        assertEq(alice.balance, 1 ether);
        assertEq(address(manager).balance, 3);
        assertEq(manager.getCampaign(id).raised, 7);
        checkContribution(id, rejecting, 3, false);
    }

    function testPaginationReturnsContiguousIdsAndTerminalCursor() public {
        (Manager.Campaign[] memory page, uint256 next) = manager.getCampaigns(1, 10);
        assertEq(page.length, 0);
        assertEq(next, 0);
        create(1, END);
        (page, next) = manager.getCampaigns(1, 20);
        assertEq(page.length, 1);
        assertEq(next, 0);
        for (uint256 i = 2; i <= 23; ++i) create(i, END);
        (page, next) = manager.getCampaigns(1, 20);
        assertEq(page.length, 20);
        assertEq(next, 21);
        for (uint256 i; i < page.length; ++i) assertEq(page[i].goal, i + 1);
        (page, next) = manager.getCampaigns(next, 20);
        assertEq(page.length, 3);
        assertEq(next, 0);
        for (uint256 i; i < page.length; ++i) assertEq(page[i].goal, i + 21);
        (page, next) = manager.getCampaigns(type(uint256).max, 1);
        assertEq(page.length, 0);
        assertEq(next, 0);
    }

    function testInvalidPageArguments() public {
        vm.expectRevert(abi.encodeWithSelector(Manager.InvalidPageStart.selector, 0));
        manager.getCampaigns(0, 10);
        vm.expectRevert(abi.encodeWithSelector(Manager.InvalidPageSize.selector, 0));
        manager.getCampaigns(1, 0);
        vm.expectRevert(abi.encodeWithSelector(Manager.InvalidPageSize.selector, 21));
        manager.getCampaigns(1, 21);
    }

    function testOnlyCurrentAdminControlsPause() public {
        vm.expectRevert(abi.encodeWithSelector(Manager.NotAdmin.selector, outsider));
        vm.prank(outsider);
        manager.pause();
        vm.expectRevert(Pausable.ExpectedPause.selector);
        vm.prank(admin);
        manager.unpause();
        vm.expectEmit(address(manager));
        emit Pausable.Paused(admin);
        vm.prank(admin);
        manager.pause();
        vm.expectRevert(Pausable.EnforcedPause.selector);
        vm.prank(admin);
        manager.pause();
        revoke(registry.DEFAULT_ADMIN_ROLE(), admin);
        vm.expectRevert(abi.encodeWithSelector(Manager.NotAdmin.selector, admin));
        vm.prank(admin);
        manager.unpause();
        assertTrue(manager.paused());
    }

    function testPauseBlocksFiveOperationsButAllowsReadsAndFinalization() public {
        uint256 win = create(1, END);
        uint256 lose = create(2, END);
        fund(win, alice, 1);
        fund(lose, bob, 1);
        vm.prank(admin);
        manager.pause();
        vm.expectRevert(Pausable.EnforcedPause.selector);
        create(1, END);
        vm.expectRevert(Pausable.EnforcedPause.selector);
        fund(win, alice, 1);
        vm.warp(END);
        vm.prank(outsider);
        manager.finalizeCampaign(win);
        manager.finalizeCampaign(lose);
        assertTrue(manager.getCampaign(win).state == SUCCESS);
        checkContribution(lose, bob, 1, false);
        (Manager.Campaign[] memory page,) = manager.getCampaigns(1, 10);
        assertEq(page.length, 2);
        vm.expectRevert(Pausable.EnforcedPause.selector);
        vm.prank(author);
        manager.withdrawFunds(win);
        vm.expectRevert(Pausable.EnforcedPause.selector);
        vm.prank(alice);
        manager.claimReward(win);
        vm.expectRevert(Pausable.EnforcedPause.selector);
        vm.prank(bob);
        manager.claimRefund(lose);
        vm.expectEmit(address(manager));
        emit Pausable.Unpaused(admin);
        vm.prank(admin);
        manager.unpause();
        assertFalse(manager.paused());
        vm.prank(author);
        manager.withdrawFunds(win);
        vm.prank(alice);
        manager.claimReward(win);
        vm.prank(bob);
        manager.claimRefund(lose);
        assertEq(address(manager).balance, 0);
        assertEq(token.totalSupply(), 1);
    }
}
