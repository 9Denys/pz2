// SPDX-License-Identifier: MIT
pragma solidity 0.8.35;

import {CrowdfundingFixture} from "./CrowdfundingFixture.sol";
import {CampaignManager as Manager} from "../../src/CampaignManager.sol";

contract CrowdfundingHandler is CrowdfundingFixture {
    enum Action {
        Create,
        Deposit,
        Advance,
        Finalize,
        Withdraw,
        Refund,
        Reward,
        Pause,
        Resume,
        Role
    }

    struct Position {
        uint256 deposited;
        uint256 refunded;
        uint256 rewarded;
    }

    struct Book {
        address author;
        uint64 deadline;
        uint256 goal;
        uint256 raised;
        uint256 paid;
        Manager.CampaignState state;
        Position[3] positions;
    }

    Book[] private books;
    bool[3] private eligible = [true, true, true];
    bool private paused;
    uint256[10] private executed;
    uint256 private redirected;
    uint256 private won;
    uint256 private lost;
    uint256 private constant LIMIT = 8;
    bool private immutable recordMetrics = vm.envOr("PZ2_RECORD_INVARIANTS", false);

    constructor() {
        deploySystem();
        // Короткий збір для розрахунків і довгий для внесків навіть наприкінці послідовності.
        open(0, 2 ether, uint64(vm.getBlockTimestamp() + 1));
        fund(0, 0, 1 ether);
        open(1, 4 ether, uint64(vm.getBlockTimestamp() + 1 days));
    }

    function open(uint256 authorIndex, uint256 goal, uint64 deadline) private {
        address author = authors[authorIndex];
        uint256 id = createAs(author, goal, deadline);
        assertEq(id, books.length + 1);
        Book storage book = books.push();
        book.author = author;
        book.goal = goal;
        book.deadline = deadline;
    }

    function fund(uint256 index, uint256 donorIndex, uint256 amount) private {
        deposit(index + 1, donors[donorIndex], amount);
        Book storage book = books[index];
        book.raised += amount;
        book.positions[donorIndex].deposited += amount;
    }

    // Спочатку пробуємо обрану дію. Якщо передумов немає, шукаємо наступну дозволену.
    function step(uint8 intent, uint32 pick, uint96 value) external {
        Action requested = Action(uint256(intent) % executed.length);
        Action[10] memory alternatives = [
            Action.Withdraw,
            Action.Refund,
            Action.Reward,
            Action.Deposit,
            Action.Finalize,
            Action.Create,
            Action.Resume,
            Action.Role,
            Action.Advance,
            Action.Pause
        ];
        uint256 priorWins = won;
        for (uint256 i; i <= alternatives.length; ++i) {
            Action action = i == 0 ? requested : alternatives[i - 1];
            if (i != 0 && action == requested) continue;
            if (perform(action, pick, value)) {
                ++executed[uint256(action)];
                if (action != requested) ++redirected;
                if (recordMetrics) {
                    vm.writeLine(
                        "cache/pz2-invariants.csv",
                        string.concat(
                            vm.toString(uint256(requested)),
                            ",",
                            vm.toString(uint256(action)),
                            ",",
                            won > priorWins ? "1" : "0"
                        )
                    );
                }
                return;
            }
        }
        revert("no enabled action");
    }

    function perform(Action action, uint256 pick, uint256 value) private returns (bool) {
        if (action == Action.Pause || action == Action.Resume) {
            bool next = action == Action.Pause;
            if (paused == next) return false;
            vm.prank(ADMIN);
            if (next) manager.pause();
            else manager.unpause();
            paused = next;
            return true;
        }
        if (action == Action.Create) {
            if (paused || books.length == LIMIT) return false;
            open(pick % authors.length, (1 + value % 6) * 1 ether, uint64(vm.getBlockTimestamp() + 1 + pick % 64));
            return true;
        }
        if (paused && action != Action.Advance && action != Action.Finalize && action != Action.Role) return false;
        for (uint256 i; i < books.length; ++i) {
            uint256 index = (pick + i) % books.length;
            if (onCampaign(action, index, pick, value)) return true;
        }
        return false;
    }

    function onCampaign(Action action, uint256 index, uint256 pick, uint256 value) private returns (bool) {
        Book storage book = books[index];
        uint256 id = index + 1;
        bool active = book.state == Manager.CampaignState.Active;
        bool accepting = active && vm.getBlockTimestamp() < book.deadline;
        if (action == Action.Advance && accepting) {
            vm.warp(vm.getBlockTimestamp() + 1 + value % 8);
            return true;
        }
        if (action == Action.Role && accepting) {
            uint256 who = pick % donors.length;
            bytes32 role = registry.CONTRIBUTOR_ROLE();
            vm.prank(ADMIN);
            if (eligible[who]) registry.revokeRole(role, donors[who]);
            else registry.grantRole(role, donors[who]);
            eligible[who] = !eligible[who];
            return true;
        }
        if (action == Action.Finalize && active && !accepting) {
            manager.finalizeCampaign(id);
            if (book.raised >= book.goal) {
                book.state = Manager.CampaignState.Successful;
                ++won;
            } else {
                book.state = Manager.CampaignState.Failed;
                ++lost;
            }
            return true;
        }
        if (action == Action.Withdraw && book.state == Manager.CampaignState.Successful) {
            uint256 beforePayment = book.author.balance;
            vm.prank(book.author);
            manager.withdrawFunds(id);
            book.paid = book.author.balance - beforePayment;
            assertEq(book.paid, book.raised);
            book.state = Manager.CampaignState.Paid;
            return true;
        }
        if (action == Action.Deposit && !accepting) return false;
        if (action == Action.Refund && book.state != Manager.CampaignState.Failed) return false;
        if (action == Action.Reward && (active || book.state == Manager.CampaignState.Failed)) return false;
        if (action != Action.Deposit && action != Action.Refund && action != Action.Reward) return false;
        for (uint256 j; j < donors.length; ++j) {
            uint256 who = (pick / LIMIT + j) % donors.length;
            Position storage position = book.positions[who];
            uint256 amount = value % 2 == 0 ? 1 + value % (3 ether) : (1 + value % 3) * 1 ether;
            if (action == Action.Deposit && eligible[who] && donors[who].balance >= amount) {
                fund(index, who, amount);
                return true;
            }
            if (position.deposited == 0) continue;
            address donor = donors[who];
            if (action == Action.Refund && position.refunded == 0) {
                uint256 beforeRefund = donor.balance;
                vm.prank(donor);
                manager.claimRefund(id);
                position.refunded = donor.balance - beforeRefund;
                assertEq(position.refunded, position.deposited);
                return true;
            }
            if (action == Action.Reward && position.rewarded == 0) {
                uint256 beforeMint = token.balanceOf(donor);
                vm.prank(donor);
                manager.claimReward(id);
                assertEq(token.balanceOf(donor) - beforeMint, position.deposited);
                position.rewarded = position.deposited;
                return true;
            }
        }
        return false;
    }

    function statistics() external view returns (uint256[10] memory, uint256, uint256, uint256) {
        return (executed, redirected, won, lost);
    }

    function checkLedger() external view {
        uint256 liabilities;
        uint256[3] memory netDeposits;
        uint256[3] memory rewards;
        uint256[2] memory payouts;
        assertEq(manager.paused(), paused);
        for (uint256 i; i < books.length; ++i) {
            Book storage b = books[i];
            Manager.Campaign memory c = manager.getCampaign(i + 1);
            assertEq(c.creator, b.author);
            assertEq(c.goal, b.goal);
            assertEq(c.deadline, b.deadline);
            assertEq(c.raised, b.raised);
            assertEq(uint256(c.state), uint256(b.state));
            assertEq(b.paid, b.state == Manager.CampaignState.Paid ? b.raised : 0);
            payouts[b.author == authors[0] ? 0 : 1] += b.paid;
            uint256 deposited;
            uint256 refunded;
            for (uint256 j; j < donors.length; ++j) {
                Position storage position = b.positions[j];
                uint256 remaining = position.deposited - position.refunded;
                (uint256 recorded, bool claimed) = manager.getContribution(i + 1, donors[j]);
                assertEq(recorded, remaining);
                assertEq(claimed, position.rewarded != 0);
                if (position.refunded != 0) assertTrue(b.state == Manager.CampaignState.Failed);
                if (claimed) {
                    assertTrue(b.state == Manager.CampaignState.Successful || b.state == Manager.CampaignState.Paid);
                }
                deposited += position.deposited;
                refunded += position.refunded;
                netDeposits[j] += remaining;
                rewards[j] += position.rewarded;
            }
            assertEq(deposited, b.raised);
            liabilities += deposited - refunded - b.paid;
        }
        assertEq(address(manager).balance, liabilities);
        uint256 supply;
        for (uint256 j; j < donors.length; ++j) {
            assertEq(donors[j].balance, FUNDS - netDeposits[j]);
            assertEq(token.balanceOf(donors[j]), rewards[j]);
            assertEq(registry.hasRole(registry.CONTRIBUTOR_ROLE(), donors[j]), eligible[j]);
            supply += rewards[j];
        }
        for (uint256 j; j < authors.length; ++j) assertEq(authors[j].balance, payouts[j]);
        assertEq(token.totalSupply(), supply);
    }
}
