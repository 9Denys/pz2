// SPDX-License-Identifier: MIT
pragma solidity 0.8.35;

import {Test} from "forge-std/Test.sol";
import {CrowdfundingHandler} from "./helpers/CrowdfundingHandler.sol";

contract CrowdfundingInvariantTest is Test {
    CrowdfundingHandler private handler;

    function setUp() public {
        handler = new CrowdfundingHandler();
        bytes4[] memory selectors = new bytes4[](1);
        selectors[0] = handler.step.selector;
        targetContract(address(handler));
        targetSelector(FuzzSelector(address(handler), selectors));
    }

    function invariant_CampaignsAccountsAndSupplyMatchLedger() public view {
        handler.checkLedger();
    }

    function afterInvariant() public {
        if (!vm.envOr("PZ2_RECORD_INVARIANTS", false)) return;
        vm.writeLine("cache/pz2-invariants.csv", "end");
    }

    function testHandlerReachesEveryActionAndBothOutcomes() public {
        handler.step(1, 0, 2 ether);
        handler.step(0, 0, 4);
        handler.step(1, 2, 1 ether - 1);
        handler.step(9, 1, 0);
        handler.step(7, 0, 0);
        handler.step(2, 0, 0);
        handler.step(3, 0, 0);
        handler.step(3, 2, 0);
        handler.step(8, 0, 0);
        handler.step(4, 0, 0);
        handler.step(5, 2, 0);
        handler.step(6, 0, 0);
        handler.checkLedger();
        (uint256[10] memory counts, uint256 redirected, uint256 won, uint256 lost) = handler.statistics();
        for (uint256 i; i < counts.length; ++i) assertGt(counts[i], 0);
        assertEq(redirected, 0);
        assertEq(won, 1);
        assertEq(lost, 1);
    }
}
