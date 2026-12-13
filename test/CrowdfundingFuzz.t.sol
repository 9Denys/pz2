// SPDX-License-Identifier: MIT
pragma solidity 0.8.35;

import {CrowdfundingFixture} from "./helpers/CrowdfundingFixture.sol";
import {CampaignManager as Manager} from "../src/CampaignManager.sol";
import {RewardToken} from "../src/RewardToken.sol";

contract CrowdfundingFuzzTest is CrowdfundingFixture {
    function setUp() public {
        deploySystem();
    }

    function checkPosition(uint256 id, address donor, uint256 expected, bool claimed) private view {
        (uint256 actual, bool flag) = manager.getContribution(id, donor);
        assertEq(actual, expected);
        assertEq(flag, claimed);
    }

    function testFuzz_SuccessPaysAuthorAndRewardsEachDonor(uint96 a, uint96 b, uint96 target, bool reverse) public {
        uint256 first = bound(a, 1, 10 ether);
        uint256 second = bound(b, 1, 10 ether);
        uint256 total = first + second;
        uint256 id = createAs(authors[0], bound(target, 1, total), 2_000);
        deposit(id, donors[0], first);
        deposit(id, donors[1], second);
        checkPosition(id, donors[0], first, false);
        checkPosition(id, donors[1], second, false);
        vm.warp(2_000);
        manager.finalizeCampaign(id);
        assertTrue(manager.getCampaign(id).state == Manager.CampaignState.Successful);
        assertEq(manager.getCampaign(id).raised, total);
        uint256 beforePayout = authors[0].balance;
        vm.prank(donors[reverse ? 1 : 0]);
        manager.claimReward(id);
        vm.prank(authors[0]);
        manager.withdrawFunds(id);
        vm.prank(donors[reverse ? 0 : 1]);
        manager.claimReward(id);
        assertEq(authors[0].balance - beforePayout, total);
        assertTrue(manager.getCampaign(id).state == Manager.CampaignState.Paid);
        assertEq(address(manager).balance, 0);
        assertEq(token.balanceOf(donors[0]), first);
        assertEq(token.balanceOf(donors[1]), second);
        assertEq(token.totalSupply(), total);
        checkPosition(id, donors[0], first, true);
        checkPosition(id, donors[1], second, true);
        vm.expectRevert(abi.encodeWithSelector(Manager.InvalidCampaignState.selector, id, Manager.CampaignState.Paid));
        vm.prank(authors[0]);
        manager.withdrawFunds(id);
        vm.expectRevert(abi.encodeWithSelector(Manager.RewardAlreadyClaimed.selector, id, donors[0]));
        vm.prank(donors[0]);
        manager.claimReward(id);
        assertEq(token.totalSupply(), total);
    }

    function testFuzz_FailedCampaignRefundsInEitherOrder(uint96 a, uint96 b, uint96 gap, bool reverse) public {
        uint256[2] memory amounts = [bound(a, 1, 10 ether), bound(b, 1, 10 ether)];
        uint256 total = amounts[0] + amounts[1];
        uint256 id = createAs(authors[0], total + bound(gap, 1, 10 ether), 2_000);
        for (uint256 i; i < 2; ++i) deposit(id, donors[i], amounts[i]);
        vm.warp(2_000);
        manager.finalizeCampaign(id);
        assertTrue(manager.getCampaign(id).state == Manager.CampaignState.Failed);
        vm.expectRevert(abi.encodeWithSelector(Manager.InvalidCampaignState.selector, id, Manager.CampaignState.Failed));
        vm.prank(authors[0]);
        manager.withdrawFunds(id);
        for (uint256 i; i < 2; ++i) {
            uint256 j = reverse ? 1 - i : i;
            address who = donors[j];
            uint256 beforeRefund = who.balance;
            vm.prank(who);
            manager.claimRefund(id);
            assertEq(who.balance - beforeRefund, amounts[j]);
            checkPosition(id, who, 0, false);
            if (i == 0) checkPosition(id, donors[1 - j], amounts[1 - j], false);
            vm.expectRevert(abi.encodeWithSelector(Manager.NoContribution.selector, id, who));
            vm.prank(who);
            manager.claimRefund(id);
        }
        assertEq(manager.getCampaign(id).raised, total);
        assertEq(address(manager).balance, 0);
        assertEq(token.totalSupply(), 0);
    }

    function testFuzz_RepeatedDepositsSettleAsOne(uint96[8] memory inputs, uint8 size, bool win) public {
        uint256 n = bound(size, 2, inputs.length);
        uint256 total;
        for (uint256 i; i < n; ++i) {
            inputs[i] = uint96(bound(inputs[i], 1, 10 ether));
            total += inputs[i];
        }
        uint256 id = createAs(authors[0], win ? total : total + 1, 2_000);
        for (uint256 i; i < n; ++i) deposit(id, donors[0], inputs[i]);
        checkPosition(id, donors[0], total, false);
        vm.warp(2_000);
        manager.finalizeCampaign(id);
        vm.prank(donors[0]);
        if (win) {
            manager.claimReward(id);
            checkPosition(id, donors[0], total, true);
            assertEq(token.balanceOf(donors[0]), total);
        } else {
            manager.claimRefund(id);
            checkPosition(id, donors[0], 0, false);
            assertEq(donors[0].balance, FUNDS);
        }
        assertEq(manager.getCampaign(id).raised, total);
    }

    function testFuzz_SettlementIsIsolated(uint96 a, uint96 b, uint96 c, bool refundFirst) public {
        uint256 win = bound(a, 1, 10 ether);
        uint256 lose = bound(b, 1, 10 ether);
        uint256 open = bound(c, 1, 10 ether);
        uint256 paidId = createAs(authors[0], win, 2_000);
        uint256 failedId = createAs(authors[1], lose + 1, 2_000);
        uint256 activeId = createAs(authors[0], open, 3_000);
        deposit(paidId, donors[0], win);
        deposit(failedId, donors[0], lose);
        deposit(activeId, donors[1], open);
        vm.warp(2_000);
        manager.finalizeCampaign(paidId);
        manager.finalizeCampaign(failedId);
        for (uint256 i; i < 2; ++i) {
            if ((i == 0) == refundFirst) {
                vm.prank(donors[0]);
                manager.claimRefund(failedId);
            } else {
                vm.prank(authors[0]);
                manager.withdrawFunds(paidId);
            }
            if (i == 0) assertEq(address(manager).balance, open + (refundFirst ? win : lose));
            checkPosition(activeId, donors[1], open, false);
        }
        assertEq(address(manager).balance, open);
        assertEq(manager.getCampaign(activeId).raised, open);
        assertTrue(manager.getCampaign(activeId).state == Manager.CampaignState.Active);
        assertEq(authors[0].balance, win);
        assertEq(donors[0].balance, FUNDS - win);
    }

    function testFuzz_DeadlineSeparatesDepositAndFinalization(uint32 delay, uint32 late, uint96 amount, bool win)
        public
    {
        uint64 end = uint64(vm.getBlockTimestamp() + bound(delay, 1, 365 days));
        uint256 value = bound(amount, 1, 10 ether);
        uint256 id = createAs(authors[0], win ? value : value + 1, end);
        vm.warp(end - 1);
        deposit(id, donors[0], value);
        vm.expectRevert(abi.encodeWithSelector(Manager.DeadlineNotReached.selector, id, end));
        manager.finalizeCampaign(id);
        vm.warp(end);
        vm.expectRevert(abi.encodeWithSelector(Manager.DeadlineReached.selector, id, end));
        deposit(id, donors[1], 1);
        vm.warp(uint256(end) + bound(late, 0, 30 days));
        vm.expectRevert(abi.encodeWithSelector(Manager.DeadlineReached.selector, id, end));
        deposit(id, donors[1], 1);
        manager.finalizeCampaign(id);
        Manager.CampaignState state = win ? Manager.CampaignState.Successful : Manager.CampaignState.Failed;
        vm.expectRevert(abi.encodeWithSelector(Manager.InvalidCampaignState.selector, id, state));
        deposit(id, donors[1], 1);
        assertTrue(manager.getCampaign(id).state == state);
        assertEq(manager.getCampaign(id).raised, value);
        checkPosition(id, donors[1], 0, false);
        assertEq(address(manager).balance, value);
    }

    function testFuzz_UnsolicitedEtherStaysOutsideRefunds(uint96 extra, uint96 contribution) public {
        uint256 surplus = bound(extra, 1, 10 ether);
        uint256 amount = bound(contribution, 1, 10 ether);
        token = new RewardToken(ADMIN);
        address nextManager = vm.computeCreateAddress(address(this), vm.getNonce(address(this)));
        assertEq(nextManager.code.length, 0);
        vm.prank(donors[2]);
        (bool sent,) = payable(nextManager).call{value: surplus}("");
        assertTrue(sent);
        manager = new Manager(address(registry), address(token));
        assertEq(address(manager), nextManager);
        vm.prank(ADMIN);
        token.transferOwnership(address(manager));
        uint256 id = createAs(authors[0], amount + 1, 2_000);
        deposit(id, donors[0], amount);
        assertEq(address(manager).balance, amount + surplus);
        checkPosition(id, donors[2], 0, false);
        vm.warp(2_000);
        manager.finalizeCampaign(id);
        vm.prank(donors[0]);
        manager.claimRefund(id);
        assertEq(manager.getCampaign(id).raised, amount);
        assertEq(address(manager).balance, surplus);
        assertEq(donors[2].balance, FUNDS - surplus);
        assertEq(donors[0].balance, FUNDS);
        assertEq(token.totalSupply(), 0);
    }

    function testFuzz_PagesMatchGeneratedSequence(uint8 count, uint8 offset, uint8 width) public {
        uint256 n = bound(count, 0, 40);
        for (uint256 i = 1; i <= n; ++i) createAs(authors[i % 2], i, 2_000);
        uint256 cursor = bound(offset, 1, n + 2);
        uint256 limit = bound(width, 1, 20);
        do {
            (Manager.Campaign[] memory page, uint256 next) = manager.getCampaigns(cursor, limit);
            uint256 length = cursor > n ? 0 : n - cursor + 1;
            if (length > limit) length = limit;
            assertEq(page.length, length);
            for (uint256 i; i < length; ++i) {
                assertEq(page[i].goal, cursor + i);
                assertEq(page[i].creator, authors[(cursor + i) % 2]);
            }
            cursor += length;
            assertEq(next, cursor > n ? 0 : cursor);
        } while (cursor <= n);
    }
}
