// SPDX-License-Identifier: MIT
pragma solidity 0.8.35;

import {ERC20} from "@openzeppelin/contracts/token/ERC20/ERC20.sol";
import {Ownable} from "@openzeppelin/contracts/access/Ownable.sol";
import {IRewardToken} from "./interfaces/IRewardToken.sol";

/// @title Токен винагород Crowdfunding
contract RewardToken is ERC20, Ownable, IRewardToken {
    /// @param initialOwner Початковий власник, який передає право емісії менеджеру кампаній.
    constructor(address initialOwner) ERC20("Crowdfunding Reward", "CFR") Ownable(initialOwner) {}

    /// @inheritdoc IRewardToken
    function mint(address to, uint256 amount) external override onlyOwner {
        _mint(to, amount);
    }
}
