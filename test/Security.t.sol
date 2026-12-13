// SPDX-License-Identifier: MIT
pragma solidity 0.8.35;

import {Test} from "forge-std/Test.sol";
import {Ownable} from "@openzeppelin/contracts/access/Ownable.sol";
import {Pausable} from "@openzeppelin/contracts/utils/Pausable.sol";
import {ReentrancyGuard} from "@openzeppelin/contracts/utils/ReentrancyGuard.sol";
import {IERC20Errors} from "@openzeppelin/contracts/interfaces/draft-IERC6093.sol";
import {CampaignManager as Manager} from "../src/CampaignManager.sol";
import {CreatorRegistry} from "../src/CreatorRegistry.sol";
import {RewardToken} from "../src/RewardToken.sol";

contract SecurityTest is Test {
    // Slot і значення статусу відповідають зафіксованому OpenZeppelin 5.7.0.
    bytes32 private constant GUARD_SLOT = 0x9b779b17422d0df92223018b32b4d1fa46e071723d6817e2486d003becc55f00;
    CreatorRegistry private registry;
    RewardToken private token;
    Manager private manager;
    address private admin = makeAddr("admin");
    address private peer = makeAddr("peer");
    address private outsider = makeAddr("outsider");
    uint256 private id;
    uint64 private constant END = 200;
    uint256 private paidToReceiver;
    uint256 private contributionAtReceipt;
    Manager.CampaignState private stateAtReceipt;
    bytes32 private guardAtReceipt;

    function setUp() public {
        vm.warp(100);
        registry = new CreatorRegistry(admin);
        token = new RewardToken(admin);
        manager = new Manager(address(registry), address(token));
        vm.startPrank(admin);
        token.transferOwnership(address(manager));
        registry.grantRole(registry.CREATOR_ROLE(), address(this));
        vm.stopPrank();
        registry.registerContributor();
        vm.prank(peer);
        registry.registerContributor();
        vm.deal(peer, 10 ether);
        vm.deal(address(this), 10 ether);
        id = manager.createCampaign("Reading room", "Books", 5 ether, END);
    }

    // Спостерігає стан під час законної виплати. До менеджера звертається лише для читання.
    receive() external payable {
        require(msg.sender == address(manager));
        paidToReceiver += msg.value;
        (contributionAtReceipt,) = manager.getContribution(id, address(this));
        stateAtReceipt = manager.getCampaign(id).state;
        guardAtReceipt = vm.load(address(manager), GUARD_SLOT);
    }

    function fundAndFinalize(uint256 own, uint256 other) private {
        manager.contribute{value: own}(id);
        vm.prank(peer);
        manager.contribute{value: other}(id);
        vm.warp(END);
        manager.finalizeCampaign(id);
    }

    function testRefundSettlesBeforeReceiptAndPreservesPeer() public {
        assertEq(address(this).balance, 10 ether);
        assertEq(peer.balance, 10 ether);
        assertEq(address(manager).balance, 0);
        fundAndFinalize(1 ether, 2 ether);
        assertEq(address(this).balance, 9 ether);
        assertEq(peer.balance, 8 ether);
        assertEq(address(manager).balance, 3 ether);
        (uint256 due,) = manager.getContribution(id, address(this));
        assertEq(due, 1 ether);
        manager.claimRefund(id);
        assertEq(paidToReceiver, 1 ether);
        assertEq(contributionAtReceipt, 0);
        assertTrue(stateAtReceipt == Manager.CampaignState.Failed);
        assertEq(guardAtReceipt, bytes32(uint256(2)));
        assertEq(vm.load(address(manager), GUARD_SLOT), bytes32(uint256(1)));
        vm.expectRevert(abi.encodeWithSelector(Manager.NoContribution.selector, id, address(this)));
        manager.claimRefund(id);
        assertEq(address(this).balance, 10 ether);
        assertEq(address(manager).balance, 2 ether);
        (uint256 peerDue,) = manager.getContribution(id, peer);
        assertEq(peerDue, 2 ether);
        vm.prank(peer);
        manager.claimRefund(id);
        assertEq(peer.balance, 10 ether);
        assertEq(address(manager).balance, 0);
        assertEq(manager.getCampaign(id).raised, 3 ether);
        assertEq(token.totalSupply(), 0);
    }

    function testPayoutEntersPaidBeforeReceipt() public {
        fundAndFinalize(2 ether, 3 ether);
        manager.withdrawFunds(id);
        assertTrue(stateAtReceipt == Manager.CampaignState.Paid);
        assertEq(contributionAtReceipt, 2 ether);
        assertEq(guardAtReceipt, bytes32(uint256(2)));
        assertEq(paidToReceiver, 5 ether);
        assertEq(address(manager).balance, 0);
        assertEq(address(this).balance, 13 ether);
    }

    function testPayoutAndRewardRightsAreScopedToCampaign() public {
        bytes32 role = registry.CREATOR_ROLE();
        vm.prank(admin);
        registry.grantRole(role, peer);
        vm.prank(peer);
        uint256 second = manager.createCampaign("Another library", "Books", 1 ether, END);
        manager.contribute{value: 5 ether}(id);
        manager.contribute{value: 1 ether}(second);
        vm.warp(END);
        manager.finalizeCampaign(id);
        manager.finalizeCampaign(second);
        vm.expectRevert(abi.encodeWithSelector(Manager.NotCampaignCreator.selector, second, address(this)));
        manager.withdrawFunds(second);
        assertEq(address(manager).balance, 6 ether);
        manager.claimReward(id);
        (uint256 otherAmount, bool otherClaimed) = manager.getContribution(second, address(this));
        assertEq(otherAmount, 1 ether);
        assertFalse(otherClaimed);
        manager.claimReward(second);
        vm.prank(peer);
        manager.withdrawFunds(second);
        assertEq(peer.balance, 11 ether);
        assertEq(token.totalSupply(), 6 ether);
        assertEq(token.balanceOf(address(this)), 6 ether);
        assertEq(address(manager).balance, 5 ether);
        assertTrue(manager.getCampaign(id).state == Manager.CampaignState.Successful);
    }

    function testEnteredGuardRejectsAllThreePaymentEntrypoints() public {
        // Ізольована перевірка модифікатора з модельованим станом блокування.
        fundAndFinalize(1 ether, 2 ether);
        bytes32 idle = vm.load(address(manager), GUARD_SLOT);
        assertEq(idle, bytes32(uint256(1)));
        vm.store(address(manager), GUARD_SLOT, bytes32(uint256(2)));
        vm.expectRevert(ReentrancyGuard.ReentrancyGuardReentrantCall.selector);
        manager.claimRefund(id);
        vm.expectRevert(ReentrancyGuard.ReentrancyGuardReentrantCall.selector);
        manager.withdrawFunds(id);
        vm.expectRevert(ReentrancyGuard.ReentrancyGuardReentrantCall.selector);
        manager.claimReward(id);
        vm.store(address(manager), GUARD_SLOT, idle);
        assertEq(address(manager).balance, 3 ether);
        assertEq(token.totalSupply(), 0);
        (uint256 due, bool claimed) = manager.getContribution(id, address(this));
        assertEq(due, 1 ether);
        assertFalse(claimed);
    }

    function testRefundRightsExcludeAdminAndNonContributor() public {
        fundAndFinalize(1 ether, 2 ether);
        vm.recordLogs();
        vm.expectRevert(abi.encodeWithSelector(Manager.NoContribution.selector, id, admin));
        vm.prank(admin);
        manager.claimRefund(id);
        vm.expectRevert(abi.encodeWithSelector(Manager.NoContribution.selector, id, outsider));
        vm.prank(outsider);
        manager.claimRefund(id);
        assertEq(vm.getRecordedLogs().length, 0);
        assertEq(address(manager).balance, 3 ether);
        (uint256 peerDue,) = manager.getContribution(id, peer);
        assertEq(peerDue, 2 ether);
        assertEq(admin.balance, 0);
        assertEq(outsider.balance, 0);
    }

    function testClosedCampaignsRejectDepositsAndFinalization() public {
        uint256 failed = manager.createCampaign("More books", "Stage two", 8 ether, END);
        manager.contribute{value: 5 ether}(id);
        vm.warp(END);
        vm.expectEmit(address(manager));
        emit Manager.CampaignFinalized(failed, Manager.CampaignState.Failed, 0);
        manager.finalizeCampaign(failed);
        manager.finalizeCampaign(id);
        manager.withdrawFunds(id);
        checkClosed(id, Manager.CampaignState.Paid);
        checkClosed(failed, Manager.CampaignState.Failed);
        assertEq(manager.getCampaign(id).raised, 5 ether);
        assertEq(manager.getCampaign(failed).raised, 0);
        assertEq(address(manager).balance, 0);
    }

    function checkClosed(uint256 campaignId, Manager.CampaignState state) private {
        bytes memory errorData = abi.encodeWithSelector(Manager.InvalidCampaignState.selector, campaignId, state);
        vm.expectRevert(errorData);
        manager.contribute{value: 1}(campaignId);
        vm.expectRevert(errorData);
        manager.finalizeCampaign(campaignId);
    }

    function testExtremeIdAndPageSize() public {
        uint256 max = type(uint256).max;
        vm.expectRevert(abi.encodeWithSelector(Manager.CampaignNotFound.selector, max));
        manager.getCampaign(max);
        vm.expectRevert(abi.encodeWithSelector(Manager.InvalidPageSize.selector, max));
        manager.getCampaigns(1, max);
        (Manager.Campaign[] memory page, uint256 next) = manager.getCampaigns(id, 1);
        assertEq(page.length, 1);
        assertEq(page[0].creator, address(this));
        assertEq(next, 0);
    }

    function testUnpauseKeepsDeadlineAndRejectsSecondUnpause() public {
        manager.contribute{value: 1 ether}(id);
        vm.prank(admin);
        manager.pause();
        vm.warp(END + 1);
        vm.startPrank(admin);
        manager.unpause();
        vm.expectRevert(Pausable.ExpectedPause.selector);
        manager.unpause();
        vm.stopPrank();
        vm.expectRevert(abi.encodeWithSelector(Manager.DeadlineReached.selector, id, END));
        manager.contribute{value: 1}(id);
        assertFalse(manager.paused());
        assertEq(manager.getCampaign(id).deadline, END);
        assertEq(manager.getCampaign(id).raised, 1 ether);
        assertEq(address(manager).balance, 1 ether);
        manager.finalizeCampaign(id);
        manager.claimRefund(id);
        assertEq(address(this).balance, 10 ether);
        assertEq(address(manager).balance, 0);
    }

    function testUnicodeByteLimits() public {
        string memory title = string.concat(string(new bytes(78)), unicode"ї");
        string memory description = string.concat(string(new bytes(510)), unicode"ї");
        uint256 valid = manager.createCampaign(title, description, 1, END);
        assertEq(manager.getCampaign(valid).title, title);
        vm.expectRevert(abi.encodeWithSelector(Manager.InvalidTitleLength.selector, 81));
        manager.createCampaign(string.concat(title, "a"), description, 1, END);
        vm.expectRevert(abi.encodeWithSelector(Manager.InvalidDescriptionLength.selector, 513));
        manager.createCampaign(title, string.concat(description, "a"), 1, END);
    }

    function testPlainEtherDoesNotRegisterContribution() public {
        (bool accepted, bytes memory data) = address(manager).call{value: 1 ether}("");
        assertFalse(accepted);
        assertEq(data.length, 0);
        assertEq(address(manager).balance, 0);
        assertEq(manager.getCampaign(id).raised, 0);
        assertEq(address(this).balance, 10 ether);
    }

    function testRevokedContributorKeepsClaimButCannotAddFunds() public {
        manager.contribute{value: 5 ether}(id);
        bytes32 role = registry.CONTRIBUTOR_ROLE();
        vm.prank(admin);
        registry.revokeRole(role, address(this));
        vm.expectRevert(abi.encodeWithSelector(Manager.ContributorRoleRequired.selector, address(this)));
        manager.contribute{value: 1}(id);
        vm.warp(END);
        manager.finalizeCampaign(id);
        manager.claimReward(id);
        assertEq(token.balanceOf(address(this)), 5 ether);
        vm.expectRevert(abi.encodeWithSelector(Manager.RewardAlreadyClaimed.selector, id, address(this)));
        manager.claimReward(id);
        assertEq(token.totalSupply(), 5 ether);
        assertEq(address(manager).balance, 5 ether);
    }

    function testInvalidTokenTransfersPreserveSupplyAndAllowance() public {
        fundAndFinalize(2 ether, 3 ether);
        manager.claimReward(id);
        vm.expectRevert(abi.encodeWithSelector(IERC20Errors.ERC20InvalidReceiver.selector, address(0)));
        token.transfer(address(0), 1);
        vm.expectRevert(abi.encodeWithSelector(IERC20Errors.ERC20InvalidSpender.selector, address(0)));
        token.approve(address(0), 1);
        vm.expectRevert(
            abi.encodeWithSelector(IERC20Errors.ERC20InsufficientBalance.selector, address(this), 2 ether, 3 ether)
        );
        token.transfer(peer, 3 ether);
        vm.expectRevert(abi.encodeWithSelector(IERC20Errors.ERC20InsufficientAllowance.selector, peer, 0, 1));
        vm.prank(peer);
        token.transferFrom(address(this), peer, 1);
        token.approve(peer, 3 ether);
        vm.expectRevert(
            abi.encodeWithSelector(IERC20Errors.ERC20InsufficientBalance.selector, address(this), 2 ether, 3 ether)
        );
        vm.prank(peer);
        token.transferFrom(address(this), peer, 3 ether);
        assertEq(token.allowance(address(this), peer), 3 ether);
        assertEq(token.totalSupply(), 2 ether);
        assertEq(token.balanceOf(address(this)), 2 ether);
        assertEq(token.balanceOf(peer), 0);
    }

    function testTokenRejectsSyntheticZeroCallerAndFormerOwnerRenunciation() public {
        vm.expectRevert(abi.encodeWithSelector(IERC20Errors.ERC20InvalidSender.selector, address(0)));
        vm.prank(address(0));
        token.transfer(peer, 0);
        vm.expectRevert(abi.encodeWithSelector(IERC20Errors.ERC20InvalidApprover.selector, address(0)));
        vm.prank(address(0));
        token.approve(peer, 1);
        vm.expectRevert(abi.encodeWithSelector(Ownable.OwnableUnauthorizedAccount.selector, admin));
        vm.prank(admin);
        token.renounceOwnership();
        assertEq(token.owner(), address(manager));
        assertEq(token.totalSupply(), 0);
    }
}
