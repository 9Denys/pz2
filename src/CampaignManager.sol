// SPDX-License-Identifier: MIT
pragma solidity 0.8.35;

import {Pausable} from "@openzeppelin/contracts/utils/Pausable.sol";
import {ReentrancyGuard} from "@openzeppelin/contracts/utils/ReentrancyGuard.sol";
import {ICreatorRegistry} from "./interfaces/ICreatorRegistry.sol";
import {IRewardToken} from "./interfaces/IRewardToken.sol";

/// @title Краудфандинг із самостійним отриманням коштів та винагород
contract CampaignManager is Pausable, ReentrancyGuard {
    enum CampaignState {
        Active,
        Successful,
        Failed,
        Paid
    }

    struct Campaign {
        address creator;
        string title;
        string description;
        uint256 goal;
        uint64 deadline;
        uint256 raised;
        CampaignState state;
    }

    ICreatorRegistry private immutable _registry;
    IRewardToken private immutable _rewardToken;
    uint256 private _campaignCount;
    mapping(uint256 => Campaign) private _campaigns;
    mapping(uint256 => mapping(address => uint256)) private _contributions;
    mapping(uint256 => mapping(address => bool)) private _rewardClaimed;

    event CampaignCreated(uint256 indexed campaignId, address indexed creator, uint256 goal, uint64 deadline);
    event ContributionAdded(uint256 indexed campaignId, address indexed contributor, uint256 amount, uint256 raised);
    event CampaignFinalized(uint256 indexed campaignId, CampaignState state, uint256 raised);
    event FundsWithdrawn(uint256 indexed campaignId, address indexed creator, uint256 amount);
    event RefundClaimed(uint256 indexed campaignId, address indexed contributor, uint256 amount);
    event RewardClaimed(uint256 indexed campaignId, address indexed contributor, uint256 amount);

    error InvalidDependency(address target);
    error DuplicateDependencies(address target);
    error CreatorRoleRequired(address account);
    error ContributorRoleRequired(address account);
    error NotAdmin(address account);
    error InvalidTitleLength(uint256 length);
    error InvalidDescriptionLength(uint256 length);
    error InvalidGoal();
    error InvalidDeadline(uint64 deadline, uint256 currentTime);
    error CampaignNotFound(uint256 campaignId);
    error InvalidCampaignState(uint256 campaignId, CampaignState actual);
    error DeadlineReached(uint256 campaignId, uint64 deadline);
    error DeadlineNotReached(uint256 campaignId, uint64 deadline);
    error ZeroContribution();
    error NotCampaignCreator(uint256 campaignId, address account);
    error EtherTransferFailed(address recipient, uint256 amount);
    error NoContribution(uint256 campaignId, address account);
    error RewardAlreadyClaimed(uint256 campaignId, address account);
    error InvalidPageStart(uint256 startId);
    error InvalidPageSize(uint256 limit);

    /// @param registry Адреса розгорнутого реєстру ролей.
    /// @param rewardToken Адреса окремого розгорнутого токена CFR.
    constructor(address registry, address rewardToken) {
        if (registry.code.length == 0) revert InvalidDependency(registry);
        if (rewardToken.code.length == 0) revert InvalidDependency(rewardToken);
        if (registry == rewardToken) revert DuplicateDependencies(registry);
        _registry = ICreatorRegistry(registry);
        _rewardToken = IRewardToken(rewardToken);
    }

    /// @notice Зареєстрований автор відкриває збір поза паузою.
    /// @param title Назва, 1–80 байтів.
    /// @param description Опис, 1–512 байтів.
    /// @param goal Додатна ціль у wei.
    /// @param deadline Майбутній час завершення у секундах Unix.
    /// @return campaignId Послідовний ідентифікатор, починаючи з 1.
    function createCampaign(string calldata title, string calldata description, uint256 goal, uint64 deadline)
        external
        whenNotPaused
        returns (uint256 campaignId)
    {
        if (!_registry.hasRole(_registry.CREATOR_ROLE(), msg.sender)) revert CreatorRoleRequired(msg.sender);
        uint256 length = bytes(title).length;
        if (length == 0 || length > 80) revert InvalidTitleLength(length);
        length = bytes(description).length;
        if (length == 0 || length > 512) revert InvalidDescriptionLength(length);
        if (goal == 0) revert InvalidGoal();
        if (deadline <= block.timestamp) revert InvalidDeadline(deadline, block.timestamp);
        campaignId = ++_campaignCount;
        Campaign storage campaign = _campaigns[campaignId];
        campaign.creator = msg.sender;
        campaign.title = title;
        campaign.description = description;
        campaign.goal = goal;
        campaign.deadline = deadline;
        emit CampaignCreated(campaignId, msg.sender, goal, deadline);
    }

    /// @notice Приймає додатний внесок від зареєстрованого вкладника до дедлайну поза паузою.
    /// @param campaignId ID активної кампанії. Внесок дорівнює msg.value у wei.
    function contribute(uint256 campaignId) external payable whenNotPaused {
        Campaign storage campaign = _campaign(campaignId);
        if (!_registry.hasRole(_registry.CONTRIBUTOR_ROLE(), msg.sender)) revert ContributorRoleRequired(msg.sender);
        _requireState(campaignId, campaign.state, CampaignState.Active);
        if (block.timestamp >= campaign.deadline) revert DeadlineReached(campaignId, campaign.deadline);
        if (msg.value == 0) revert ZeroContribution();
        _contributions[campaignId][msg.sender] += msg.value;
        campaign.raised += msg.value;
        emit ContributionAdded(campaignId, msg.sender, msg.value, campaign.raised);
    }

    /// @notice Будь-хто може зафіксувати результат від моменту дедлайну, зокрема під час паузи.
    /// @param campaignId ID кампанії у стані Active.
    function finalizeCampaign(uint256 campaignId) external {
        Campaign storage campaign = _campaign(campaignId);
        _requireState(campaignId, campaign.state, CampaignState.Active);
        if (block.timestamp < campaign.deadline) revert DeadlineNotReached(campaignId, campaign.deadline);
        campaign.state = campaign.raised >= campaign.goal ? CampaignState.Successful : CampaignState.Failed;
        emit CampaignFinalized(campaignId, campaign.state, campaign.raised);
    }

    /// @notice Записаний автор одноразово отримує весь збір у wei після успіху, поза паузою.
    /// @param campaignId ID успішної кампанії автора.
    function withdrawFunds(uint256 campaignId) external whenNotPaused nonReentrant {
        Campaign storage campaign = _campaign(campaignId);
        if (msg.sender != campaign.creator) revert NotCampaignCreator(campaignId, msg.sender);
        _requireState(campaignId, campaign.state, CampaignState.Successful);
        uint256 amount = campaign.raised;
        campaign.state = CampaignState.Paid;
        _payCaller(amount);
        emit FundsWithdrawn(campaignId, msg.sender, amount);
    }

    /// @notice Повертає викликачу його залишок у wei після невдалого збору, поза паузою.
    /// @param campaignId ID кампанії у стані Failed.
    function claimRefund(uint256 campaignId) external whenNotPaused nonReentrant {
        Campaign storage campaign = _campaign(campaignId);
        _requireState(campaignId, campaign.state, CampaignState.Failed);
        uint256 amount = _contributionOfCaller(campaignId);
        delete _contributions[campaignId][msg.sender];
        _payCaller(amount);
        emit RefundClaimed(campaignId, msg.sender, amount);
    }

    /// @notice Поза паузою видає одну мінімальну одиницю CFR за кожен внесений wei, один раз.
    /// @param campaignId ID успішної або виплаченої кампанії з внеском викликача.
    function claimReward(uint256 campaignId) external whenNotPaused nonReentrant {
        CampaignState state = _campaign(campaignId).state;
        if (state != CampaignState.Successful && state != CampaignState.Paid) {
            revert InvalidCampaignState(campaignId, state);
        }
        uint256 amount = _contributionOfCaller(campaignId);
        if (_rewardClaimed[campaignId][msg.sender]) revert RewardAlreadyClaimed(campaignId, msg.sender);
        _rewardClaimed[campaignId][msg.sender] = true;
        _rewardToken.mint(msg.sender, amount);
        emit RewardClaimed(campaignId, msg.sender, amount);
    }

    /// @param campaignId ID наявної кампанії.
    /// @return campaign Дані зі збереженим станом та історичним збором у wei.
    function getCampaign(uint256 campaignId) external view returns (Campaign memory campaign) {
        return _campaign(campaignId);
    }

    /// @param startId ID першого запису (від 1 включно).
    /// @param limit Кількість запитаних записів від 1 до 20.
    /// @return page Записи за зростанням ID. ID елемента дорівнює startId + індекс.
    /// @return nextId ID наступної сторінки або 0 у кінці списку.
    function getCampaigns(uint256 startId, uint256 limit)
        external
        view
        returns (Campaign[] memory page, uint256 nextId)
    {
        if (startId == 0) revert InvalidPageStart(startId);
        if (limit == 0 || limit > 20) revert InvalidPageSize(limit);
        if (startId > _campaignCount) return (new Campaign[](0), 0);
        uint256 remaining = _campaignCount - startId + 1;
        uint256 size = limit < remaining ? limit : remaining;
        page = new Campaign[](size);
        for (uint256 i; i < size; ++i) page[i] = _campaigns[startId + i];
        nextId = size < remaining ? startId + size : 0;
    }

    /// @param campaignId ID наявної кампанії.
    /// @param account Адреса вкладника.
    /// @return amount Внесок у wei, після повернення дорівнює нулю.
    /// @return rewardClaimed Чи отримано CFR за цим внеском.
    function getContribution(uint256 campaignId, address account)
        external
        view
        returns (uint256 amount, bool rewardClaimed)
    {
        _campaign(campaignId);
        return (_contributions[campaignId][account], _rewardClaimed[campaignId][account]);
    }

    /// @notice Поточний адміністратор зупиняє створення, внески й отримання ETH та CFR.
    function pause() external {
        _requireAdmin();
        _pause();
    }

    /// @notice Поточний адміністратор відновлює операції. Дедлайни залишаються початковими.
    function unpause() external {
        _requireAdmin();
        _unpause();
    }

    function _requireAdmin() private view {
        if (!_registry.hasRole(_registry.DEFAULT_ADMIN_ROLE(), msg.sender)) revert NotAdmin(msg.sender);
    }

    function _campaign(uint256 id) private view returns (Campaign storage campaign) {
        campaign = _campaigns[id];
        // Кожна створена кампанія має ненульовий дедлайн, який зберігається в усіх станах.
        if (campaign.deadline == 0) revert CampaignNotFound(id);
    }

    function _requireState(uint256 id, CampaignState actual, CampaignState expected) private pure {
        if (actual != expected) revert InvalidCampaignState(id, actual);
    }

    function _contributionOfCaller(uint256 id) private view returns (uint256 amount) {
        amount = _contributions[id][msg.sender];
        if (amount == 0) revert NoContribution(id, msg.sender);
    }

    function _payCaller(uint256 amount) private {
        (bool sent,) = msg.sender.call{value: amount}("");
        if (!sent) revert EtherTransferFailed(msg.sender, amount);
    }
}
