// SPDX-License-Identifier: MIT
pragma solidity ^0.8.19;

import {IERC20} from "lib/openzeppelin-contracts/contracts/interfaces/IERC20.sol";

interface IStrategy {
    // deposit 'amount' of want token from vault to strategy
    function deposit(uint256 amount) external;

    // withdraw up to 'amount' of want token from strategy back to vault.
    // returns actual withdrawn amount
    function withdraw(uint256 amount) external returns (uint256);

    // harvest: realize rewards, swap to want token and transfer to vault. Returns amount of want tokens returned to vault (profit).
    function harvest() external returns (uint256);

    // panic: emergency withdraw all funds back to vault; pause all risky activity
    function panic() external;

    // retire: retire strategy, withdraw everything to vault
    function retire() external;

    // total assets managed by strategy (in want token)
    function totalAssets() external view returns (uint256);
}
