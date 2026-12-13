// SPDX-License-Identifier: MIT
pragma solidity 0.8.35;

import {Test} from "forge-std/Test.sol";
import {Ownable} from "@openzeppelin/contracts/access/Ownable.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {IERC20Errors} from "@openzeppelin/contracts/interfaces/draft-IERC6093.sol";
import {RewardToken} from "../src/RewardToken.sol";
import {IRewardToken} from "../src/interfaces/IRewardToken.sol";

contract RewardTokenTest is Test {
    RewardToken internal token;
    address internal owner = makeAddr("owner");
    address internal holder = makeAddr("holder");
    address internal successor = makeAddr("successor");

    function setUp() public {
        token = new RewardToken(owner);
    }

    function testInitialMetadataSupplyAndOwner() public view {
        assertEq(token.name(), "Crowdfunding Reward");
        assertEq(token.symbol(), "CFR");
        assertEq(token.decimals(), 18);
        assertEq(token.totalSupply(), 0);
        assertEq(token.balanceOf(owner), 0);
        assertEq(token.owner(), owner);
    }

    function testConstructorRejectsZeroOwner() public {
        vm.expectRevert(abi.encodeWithSelector(Ownable.OwnableInvalidOwner.selector, address(0)));
        new RewardToken(address(0));
    }

    function testOwnerMintsExactUnitsThroughInterface() public {
        IRewardToken issuer = IRewardToken(address(token));
        vm.startPrank(owner);
        vm.expectEmit(address(token));
        emit IERC20.Transfer(address(0), holder, 1);
        issuer.mint(holder, 1);
        issuer.mint(holder, 0.5 ether);
        vm.stopPrank();
        assertEq(token.balanceOf(holder), 0.5 ether + 1);
        assertEq(token.totalSupply(), 0.5 ether + 1);
    }

    function testNonOwnerCannotMint() public {
        vm.expectRevert(abi.encodeWithSelector(Ownable.OwnableUnauthorizedAccount.selector, holder));
        vm.prank(holder);
        token.mint(holder, 1);
        assertEq(token.balanceOf(holder), 0);
        assertEq(token.totalSupply(), 0);
    }

    function testMintRejectsZeroRecipient() public {
        vm.expectRevert(abi.encodeWithSelector(IERC20Errors.ERC20InvalidReceiver.selector, address(0)));
        vm.prank(owner);
        token.mint(address(0), 1);
        assertEq(token.totalSupply(), 0);
        assertEq(token.balanceOf(address(0)), 0);
    }

    function testZeroMintEmitsTransferAndPreservesBalance() public {
        vm.startPrank(owner);
        token.mint(holder, 5);
        vm.expectEmit(address(token));
        emit IERC20.Transfer(address(0), holder, 0);
        token.mint(holder, 0);
        vm.stopPrank();
        assertEq(token.balanceOf(holder), 5);
        assertEq(token.totalSupply(), 5);
    }

    function testHandoverReplacesMintAuthority() public {
        vm.expectEmit(address(token));
        emit Ownable.OwnershipTransferred(owner, successor);
        vm.prank(owner);
        token.transferOwnership(successor);
        assertEq(token.owner(), successor);
        vm.expectRevert(abi.encodeWithSelector(Ownable.OwnableUnauthorizedAccount.selector, owner));
        vm.prank(owner);
        token.mint(holder, 1);
        assertEq(token.totalSupply(), 0);
        assertEq(token.balanceOf(holder), 0);
        vm.prank(successor);
        token.mint(holder, 2);
        assertEq(token.balanceOf(holder), 2);
        assertEq(token.totalSupply(), 2);
    }

    function testOutsiderCannotTransferOwnership() public {
        vm.expectRevert(abi.encodeWithSelector(Ownable.OwnableUnauthorizedAccount.selector, holder));
        vm.prank(holder);
        token.transferOwnership(holder);
        assertEq(token.owner(), owner);
    }

    function testTransferOwnershipRejectsZeroAddress() public {
        vm.expectRevert(abi.encodeWithSelector(Ownable.OwnableInvalidOwner.selector, address(0)));
        vm.prank(owner);
        token.transferOwnership(address(0));
        assertEq(token.owner(), owner);
    }

    function testStandardTransferPreservesSupply() public {
        vm.prank(owner);
        token.mint(holder, 12);
        vm.expectEmit(address(token));
        emit IERC20.Transfer(holder, successor, 5);
        vm.prank(holder);
        assertTrue(token.transfer(successor, 5));
        assertEq(token.balanceOf(holder), 7);
        assertEq(token.balanceOf(successor), 5);
        assertEq(token.totalSupply(), 12);
    }

    function testAllowanceAuthorizesDelegatedTransfer() public {
        vm.prank(owner);
        token.mint(holder, 12);
        vm.expectEmit(address(token));
        emit IERC20.Approval(holder, successor, 8);
        vm.prank(holder);
        assertTrue(token.approve(successor, 8));
        vm.prank(successor);
        assertTrue(token.transferFrom(holder, owner, 5));
        assertEq(token.allowance(holder, successor), 3);
        assertEq(token.balanceOf(owner), 5);
        assertEq(token.balanceOf(holder), 7);
        assertEq(token.totalSupply(), 12);
    }
}
