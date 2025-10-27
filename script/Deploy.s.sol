// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.19;

import "forge-std/Script.sol";
import "../src/Vault.sol";
import "../src/Strategy.sol";
import "../src/MockERC20.sol";

contract DeployScript is Script {
    function run() external {
        vm.startBroadcast();

        // 1. Деплойим тестовый want-token
        MockERC20 want = new MockERC20("MockWant", "MWT");

        // 2. Деплойим Vault
        Vault vault = new Vault(
            IERC20(address(want)),
            "MyVault Token",
            "VAULT",
            msg.sender // owner
        );

        // 3. Деплой стратегии (привязываем к vault)
        Strategy strategy = new Strategy(
            IERC20(address(want)),
            address(vault),
            msg.sender // owner
        );

        // 4. Добавляем стратегию в Vault
        vault.addStrategy(IStrategy(address(strategy)));

        vm.stopBroadcast();
    }
}
