// SPDX-License-Identifier: MIT
pragma solidity 0.8.35;

import {AccessControl} from "@openzeppelin/contracts/access/AccessControl.sol";

/// @title Реєстр ролей Crowdfunding
/// @notice Адміністратор керує ролями через стандартний API AccessControl.
contract CreatorRegistry is AccessControl {
    /// @notice Право створювати нові кампанії.
    bytes32 public constant CREATOR_ROLE = keccak256("CREATOR_ROLE");
    /// @notice Право робити нові внески.
    bytes32 public constant CONTRIBUTOR_ROLE = keccak256("CONTRIBUTOR_ROLE");

    /// @notice Початковим адміністратором має бути ненульова адреса.
    error InvalidAdmin(address account);

    /// @param initialAdmin Адреса, яка отримає лише DEFAULT_ADMIN_ROLE.
    constructor(address initialAdmin) {
        if (initialAdmin == address(0)) revert InvalidAdmin(initialAdmin);
        _grantRole(DEFAULT_ADMIN_ROLE, initialAdmin);
    }

    /// @notice Надає викликачу роль вкладника. Повторна реєстрація є ідемпотентною.
    function registerContributor() external {
        _grantRole(CONTRIBUTOR_ROLE, msg.sender);
    }
}
