// SPDX-License-Identifier: MIT
pragma solidity ^0.8.19;

import {SafeERC20} from "lib/openzeppelin-contracts/contracts/token/ERC20/utils/SafeERC20.sol";
import {Ownable} from "lib/openzeppelin-contracts/contracts/access/Ownable.sol";
import "./IStrategy.sol";
import {IERC20} from "lib/openzeppelin-contracts/contracts/interfaces/IERC20.sol";

contract Strategy is IStrategy, Ownable {
    using SafeERC20 for IERC20;

    IERC20 public immutable want;
    address public vault;
    bool public paused;

    event Deposited(address indexed from, uint256 amount);
    event Withdrawn(address indexed to, uint256 amount);
    event Harvested(uint256 profit);
    event Panicked();
    event Retired();

    constructor(IERC20 _want, address _vault, address initialOwner) Ownable(initialOwner) {
        require(address(_want) != address(0), "zero");
        require(_vault != address(0), "zero");
        want = _want;
        vault = _vault;
    }

    modifier onlyVault() {
        require(msg.sender == vault, "only vault");
        _;
    }

    function deposit(uint256 amount) external override onlyVault {
        require(!paused, "paused");
        // In a real strategy you'd use 'want' to provide liquidity or stake
        // Here we simply keep it.
        emit Deposited(msg.sender, amount);
    }

    function withdraw(uint256 amount) external override onlyVault returns (uint256) {
        uint256 bal = want.balanceOf(address(this));
        uint256 toSend = amount > bal ? bal : amount;
        if (toSend > 0) {
            want.safeTransfer(vault, toSend);
        }
        emit Withdrawn(vault, toSend);
        return toSend;
    }

    function harvest() external override onlyVault returns (uint256) {
        // In a real strategy you claim rewards, swap to want and transfer to vault.
        // Example: pretend we made 1% profit of current balance
        uint256 bal = want.balanceOf(address(this));
        if (bal == 0) return 0;
        uint256 profit = bal / 100; // 1% (for demo)
        // mint/procure profit externally in real integrations; here we simulate by minting from owner in tests or sending tokens
        // For demo, if we have extra tokens, we transfer to vault:
        uint256 available = want.balanceOf(address(this));
        uint256 toReturn = profit <= available ? profit : available;
        if (toReturn > 0) {
            want.safeTransfer(vault, toReturn);
        }
        emit Harvested(toReturn);
        return toReturn;
    }

    function panic() external override onlyVault {
        paused = true;
        // withdraw all to vault
        uint256 bal = want.balanceOf(address(this));
        if (bal > 0) {
            want.safeTransfer(vault, bal);
        }
        emit Panicked();
    }

    function retire() external override onlyVault {
        paused = true;
        uint256 bal = want.balanceOf(address(this));
        if (bal > 0) {
            want.safeTransfer(vault, bal);
        }
        emit Retired();
    }

    function totalAssets() external view override returns (uint256) {
        return want.balanceOf(address(this));
    }

    // owner helper to rescue tokens (for tests or emergency)
    function emergencyWithdrawToken(IERC20 token, address to) external onlyOwner {
        uint256 bal = token.balanceOf(address(this));
        token.safeTransfer(to, bal);
    }
}
