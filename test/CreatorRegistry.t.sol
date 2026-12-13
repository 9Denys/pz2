// SPDX-License-Identifier: MIT
pragma solidity 0.8.35;

import {Test} from "forge-std/Test.sol";
import {IAccessControl} from "@openzeppelin/contracts/access/IAccessControl.sol";
import {CreatorRegistry} from "../src/CreatorRegistry.sol";
import {ICreatorRegistry} from "../src/interfaces/ICreatorRegistry.sol";

contract CreatorRegistryTest is Test {
    CreatorRegistry internal registry;
    ICreatorRegistry internal reader;
    address internal admin = makeAddr("admin");
    address internal user = makeAddr("user");
    bytes32 internal constant ADMIN = 0x00;
    bytes32 internal constant CREATOR = keccak256("CREATOR_ROLE");
    bytes32 internal constant CONTRIBUTOR = keccak256("CONTRIBUTOR_ROLE");

    function setUp() public {
        registry = new CreatorRegistry(admin);
        reader = ICreatorRegistry(address(registry));
    }

    function testInitialRolesThroughManagerInterface() public view {
        assertEq(reader.DEFAULT_ADMIN_ROLE(), ADMIN);
        assertEq(reader.CREATOR_ROLE(), CREATOR);
        assertEq(reader.CONTRIBUTOR_ROLE(), CONTRIBUTOR);
        assertTrue(reader.hasRole(ADMIN, admin));
        assertFalse(reader.hasRole(CREATOR, admin));
        assertFalse(reader.hasRole(CONTRIBUTOR, admin));
        assertFalse(reader.hasRole(ADMIN, address(this)));
        assertFalse(reader.hasRole(ADMIN, user));
        assertFalse(reader.hasRole(CREATOR, user));
        assertFalse(reader.hasRole(CONTRIBUTOR, user));
    }

    function testRejectsZeroInitialAdmin() public {
        vm.expectRevert(abi.encodeWithSelector(CreatorRegistry.InvalidAdmin.selector, address(0)));
        new CreatorRegistry(address(0));
    }

    function testRegistrationGrantsOnlyContributorAndIsIdempotent() public {
        vm.expectEmit(address(registry));
        emit IAccessControl.RoleGranted(CONTRIBUTOR, user, user);
        vm.prank(user);
        registry.registerContributor();
        assertTrue(reader.hasRole(CONTRIBUTOR, user));
        assertFalse(reader.hasRole(ADMIN, user));
        assertFalse(reader.hasRole(CREATOR, user));

        vm.recordLogs();
        vm.prank(user);
        registry.registerContributor();
        assertEq(vm.getRecordedLogs().length, 0);
        assertTrue(reader.hasRole(CONTRIBUTOR, user));
    }

    function testAdminGrantsAndRevokesCreatorIndependently() public {
        vm.prank(user);
        registry.registerContributor();
        vm.startPrank(admin);
        vm.expectEmit(address(registry));
        emit IAccessControl.RoleGranted(CREATOR, user, admin);
        registry.grantRole(CREATOR, user);
        assertTrue(reader.hasRole(CREATOR, user));
        vm.expectEmit(address(registry));
        emit IAccessControl.RoleRevoked(CREATOR, user, admin);
        registry.revokeRole(CREATOR, user);
        vm.stopPrank();
        assertFalse(reader.hasRole(CREATOR, user));
        assertTrue(reader.hasRole(CONTRIBUTOR, user));
    }

    function testOutsiderCannotGrantCreator() public {
        expectDeniedGrant(CREATOR);
    }

    function testContributorCannotGrantCreatorOrAdmin() public {
        vm.prank(user);
        registry.registerContributor();
        expectDeniedGrant(CREATOR);
        expectDeniedGrant(ADMIN);
    }

    function testCreatorCannotGrantAdmin() public {
        vm.prank(admin);
        registry.grantRole(CREATOR, user);
        expectDeniedGrant(ADMIN);
    }

    function expectDeniedGrant(bytes32 role) internal {
        vm.expectRevert(abi.encodeWithSelector(IAccessControl.AccessControlUnauthorizedAccount.selector, user, ADMIN));
        vm.prank(user);
        registry.grantRole(role, user);
        assertFalse(reader.hasRole(role, user));
    }

    function testOutsiderCannotRevokeAnotherRole() public {
        vm.expectRevert(abi.encodeWithSelector(IAccessControl.AccessControlUnauthorizedAccount.selector, user, ADMIN));
        vm.prank(user);
        registry.revokeRole(ADMIN, admin);
        assertTrue(reader.hasRole(ADMIN, admin));
    }

    function testCannotRenounceForAnotherAccount() public {
        vm.expectRevert(IAccessControl.AccessControlBadConfirmation.selector);
        vm.prank(user);
        registry.renounceRole(ADMIN, admin);
        assertTrue(reader.hasRole(ADMIN, admin));
    }

    function testContributorCanRegisterAgainAfterRenouncing() public {
        vm.startPrank(user);
        registry.registerContributor();
        registry.renounceRole(CONTRIBUTOR, user);
        assertFalse(reader.hasRole(CONTRIBUTOR, user));
        registry.registerContributor();
        assertTrue(reader.hasRole(CONTRIBUTOR, user));
        vm.stopPrank();
    }

    function testLastAdminCanRenounceAndLoseAccess() public {
        vm.startPrank(admin);
        registry.renounceRole(ADMIN, admin);
        assertFalse(reader.hasRole(ADMIN, admin));
        vm.expectRevert(abi.encodeWithSelector(IAccessControl.AccessControlUnauthorizedAccount.selector, admin, ADMIN));
        registry.grantRole(ADMIN, admin);
        vm.stopPrank();
        assertFalse(reader.hasRole(ADMIN, admin));
    }

    function testLastAdminCanRevokeOwnRole() public {
        vm.prank(admin);
        registry.revokeRole(ADMIN, admin);
        assertFalse(reader.hasRole(ADMIN, admin));
    }

    function testSecondAdminCanRestoreAdministrativeAccess() public {
        vm.startPrank(admin);
        registry.grantRole(ADMIN, user);
        registry.renounceRole(ADMIN, admin);
        vm.stopPrank();
        vm.prank(user);
        registry.grantRole(ADMIN, admin);
        assertTrue(reader.hasRole(ADMIN, admin));
    }
}
