// SPDX-License-Identifier: MIT
pragma solidity 0.8.35;

/// @notice Читання поточних прав для менеджера кампаній.
interface ICreatorRegistry {
    /// @return Ідентифікатор ролі адміністратора.
    function DEFAULT_ADMIN_ROLE() external view returns (bytes32);

    /// @return Ідентифікатор ролі автора.
    function CREATOR_ROLE() external view returns (bytes32);

    /// @return Ідентифікатор ролі вкладника.
    function CONTRIBUTOR_ROLE() external view returns (bytes32);

    /// @param role Ідентифікатор ролі.
    /// @param account Адреса користувача.
    /// @return Чи належить адресі вказана роль.
    function hasRole(bytes32 role, address account) external view returns (bool);
}
