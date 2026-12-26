// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {ReentrancyGuard} from "@openzeppelin/contracts/utils/ReentrancyGuard.sol";

/// @notice ETH accounting shared by the four applications. The beneficiary has no administrative powers.
abstract contract PullPayments is ReentrancyGuard {
    address public immutable launchOwner;
    mapping(address account => uint256 amount) public pendingWithdrawals;
    uint256 public totalPending;

    error InvalidAddress();
    error IncorrectPayment(uint256 expected, uint256 received);
    error NothingToWithdraw();
    error WithdrawalFailed();

    event PaymentAccrued(address indexed account, uint256 amount);
    event Withdrawn(address indexed account, address indexed recipient, uint256 amount);

    constructor(address launchOwner_) {
        if (launchOwner_ == address(0) || launchOwner_ == address(this)) revert InvalidAddress();
        launchOwner = launchOwner_;
    }

    function withdraw() external nonReentrant {
        _withdraw(payable(msg.sender));
    }

    /// @notice Route only your own credit to another address (also supports contracts that reject ETH).
    function withdrawTo(address payable recipient) external nonReentrant {
        if (recipient == address(0) || recipient == address(this)) revert InvalidAddress();
        _withdraw(recipient);
    }

    function _withdraw(address payable recipient) private {
        uint256 amount = pendingWithdrawals[msg.sender];
        if (amount == 0) revert NothingToWithdraw();
        pendingWithdrawals[msg.sender] = 0;
        totalPending -= amount;
        emit Withdrawn(msg.sender, recipient, amount);
        (bool success,) = recipient.call{value: amount}("");
        if (!success) revert WithdrawalFailed();
    }

    function _credit(address account, uint256 amount) internal {
        if (amount == 0) return;
        pendingWithdrawals[account] += amount;
        totalPending += amount;
        emit PaymentAccrued(account, amount);
    }

    function _requirePayment(uint256 amount) internal view {
        if (msg.value != amount) revert IncorrectPayment(amount, msg.value);
    }
}
