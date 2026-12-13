// SPDX-License-Identifier: MIT
pragma solidity 0.8.35;

import {ReentrancyGuard} from "@openzeppelin/contracts/utils/ReentrancyGuard.sol";
import {CampaignManager as Manager} from "../src/CampaignManager.sol";
import {CrowdfundingFixture} from "./helpers/CrowdfundingFixture.sol";

interface IRefund {
    function claimRefund(uint256 id) external;
}

// Лише для Foundry. Один невдалий збір із двома внесками по 1 wei.
contract RefundLesson {
    mapping(address => uint256) public credit;

    function deposit() external payable {
        require(msg.value == 1 && credit[msg.sender] == 0);
        credit[msg.sender] = msg.value;
    }

    function claimRefund(uint256 id) external {
        uint256 amount = credit[msg.sender];
        require(id == 1 && amount == 1);
        (bool sent,) = msg.sender.call{value: amount}("");
        require(sent);
        delete credit[msg.sender]; // Навмисна помилка моделі: облік оновлюється запізно.
    }
}

contract ReentrancyDemoTest is CrowdfundingFixture {
    RefundLesson private lesson;
    IRefund private pool;
    uint256 private receipts;
    uint256 private creditAtReceipt;
    bytes private rejection;

    function fundParticipants() private {
        vm.deal(address(this), 1);
        vm.deal(donors[0], 1);
    }

    function credit(address account) private view returns (uint256 amount) {
        if (address(lesson) != address(0)) return lesson.credit(account);
        (amount,) = manager.getContribution(1, account);
    }

    // Тестовий контракт робить рівно одну вкладену спробу під час першої виплати.
    receive() external payable {
        require(msg.sender == address(pool) && msg.value == 1);
        if (++receipts != 1) return;
        creditAtReceipt = credit(address(this));
        try pool.claimRefund(1) {}
        catch (bytes memory reason) {
            rejection = reason;
        }
    }

    function compareRefund() private {
        assertEq(address(pool).balance, 2);
        assertEq(address(this).balance, 0);
        assertEq(donors[0].balance, 0);
        assertEq(credit(address(this)), 1);
        assertEq(credit(donors[0]), 1);
        pool.claimRefund(1);
        assertEq(credit(address(this)), 0);
        assertEq(credit(donors[0]), 1);
        assertEq(donors[0].balance, 0);
        // Після завершення виплати повторна вимога має відхилятися вже через нульовий внесок.
        try pool.claimRefund(1) {
            fail();
        } catch (bytes memory reason) {
            if (address(pool) == address(manager)) {
                assertEq(reason, abi.encodeWithSelector(Manager.NoContribution.selector, 1, address(this)));
            }
        }
        emit log_named_uint("Credit during first receipt (wei)", creditAtReceipt);
        emit log_named_uint("Receiver balance (wei)", address(this).balance);
        emit log_named_uint("Pool balance before peer refund (wei)", address(pool).balance);
        emit log_named_uint("Peer credit (wei)", credit(donors[0]));
    }

    function testLessonPaysTwiceAndLeavesPeerUnfunded() public {
        fundParticipants();
        lesson = new RefundLesson();
        pool = IRefund(address(lesson));
        lesson.deposit{value: 1}();
        vm.prank(donors[0]);
        lesson.deposit{value: 1}();
        compareRefund();
        assertEq(creditAtReceipt, 1);
        assertEq(receipts, 2);
        assertEq(rejection.length, 0);
        assertEq(address(this).balance, 2);
        assertEq(address(pool).balance, 0);
        vm.prank(donors[0]);
        try pool.claimRefund(1) {
            fail();
        } catch {
            assertEq(credit(donors[0]), 1);
            assertEq(donors[0].balance, 0);
        }
        emit log_named_uint("Peer balance after refund attempt (wei)", donors[0].balance);
    }

    function testManagerBlocksNestedRefundAndPaysPeer() public {
        deploySystem();
        fundParticipants();
        pool = IRefund(address(manager));
        registry.registerContributor();
        assertEq(createAs(authors[0], 3, 2_000), 1);
        manager.contribute{value: 1}(1);
        deposit(1, donors[0], 1);
        vm.warp(2_000);
        manager.finalizeCampaign(1);
        assertTrue(manager.getCampaign(1).state == Manager.CampaignState.Failed);
        compareRefund();
        assertEq(creditAtReceipt, 0);
        assertEq(receipts, 1);
        assertEq(rejection, abi.encodeWithSelector(ReentrancyGuard.ReentrancyGuardReentrantCall.selector));
        assertEq(address(this).balance, 1);
        assertEq(address(pool).balance, 1);
        vm.prank(donors[0]);
        pool.claimRefund(1);
        assertEq(credit(donors[0]), 0);
        assertEq(donors[0].balance, 1);
        assertEq(address(pool).balance, 0);
        assertEq(manager.getCampaign(1).raised, 2);
        assertEq(token.totalSupply(), 0);
        emit log_named_uint("Peer balance after refund attempt (wei)", donors[0].balance);
    }
}
