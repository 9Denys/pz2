// SPDX-License-Identifier: MIT
pragma solidity 0.8.35;

/// @notice Інтерфейс емісії CFR для менеджера кампаній.
interface IRewardToken {
    /// @notice Випускає CFR. Доступ має лише власник токена.
    /// @param to Ненульова адреса одержувача.
    /// @param amount Кількість мінімальних одиниць CFR.
    function mint(address to, uint256 amount) external;
}
