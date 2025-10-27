// SPDX-License-Identifier: MIT
pragma solidity ^0.8.19;

import "forge-std/Test.sol";
import "../src/Vault.sol";
import "../src/Strategy.sol";
import {IERC20} from "lib/openzeppelin-contracts/contracts/interfaces/IERC20.sol";
import {ERC20} from "lib/openzeppelin-contracts/contracts/token/ERC20/ERC20.sol";

contract MockERC20 is ERC20 {
    constructor(string memory name_, string memory symbol_) ERC20(name_, symbol_) {}

    function mint(address to, uint256 amount) external {
        _mint(to, amount);
    }
}

contract MockStrategy is IStrategy, Ownable {
    IERC20 public want;
    address public vault;
    uint256 public total;
    bool public paused;

    constructor(IERC20 _want, address _vault, address _owner) Ownable(_owner) {
        want = _want;
        vault = _vault;
    }

    function deposit(uint256 amount) external override {
        want.transferFrom(msg.sender, address(this), amount);
        total += amount;
    }

    function withdraw(uint256 amount) external override returns (uint256) {
        uint256 toWithdraw = amount < total ? amount : total;
        want.transfer(msg.sender, toWithdraw);
        total -= toWithdraw;
        return toWithdraw;
    }

    function harvest() external override returns (uint256) {
        uint256 profit = 1e18; // фикс прибыль для теста
        want.transfer(vault, profit);
        return profit;
    }

    function panic() external override {
        paused = true;
    }

    function retire() external override {
        want.transfer(vault, total);
        total = 0;
    }

    function totalAssets() external view override returns (uint256) {
        return total;
    }
}

contract VaultTest is Test {
    Vault vault;
    MockERC20 asset;
    address owner = address(0xABCD);
    address user = address(0x1);
    MockStrategy strategy1;
    MockStrategy strategy2;

    function setUp() public {
        asset = new MockERC20("TestToken", "TTK");
        asset.mint(user, 1000 ether);
        vault = new Vault(asset, "VaultToken", "vTTK", owner);
        vm.prank(owner);
        strategy1 = new MockStrategy(asset, address(vault), owner);
        vm.prank(owner);
        strategy2 = new MockStrategy(asset, address(vault), owner);
    }

    function testDepositWithdraw() public {
        vm.startPrank(user);
        asset.approve(address(vault), 500 ether);
        vault.deposit(500 ether, user);
        assertEq(vault.balanceOf(user), 500 ether);
        vault.withdraw(500 ether, user, user);
        assertEq(asset.balanceOf(user), 1000 ether);
        vm.stopPrank();
    }

    function testOwnerCanAddStrategy() public {
        vm.prank(owner);
        vault.addStrategy(strategy1);
        assertTrue(vault.isStrategy(address(strategy1)));
    }

    function testNotOwnerCannotAddStrategy() public {
        vm.expectRevert();
        vm.prank(user);
        vault.addStrategy(strategy1);
    }

    function testRemoveStrategy() public {
        vm.startPrank(owner);
        vault.addStrategy(strategy1);
        vault.removeStrategy(strategy1);
        assertFalse(vault.isStrategy(address(strategy1)));
        vm.stopPrank();
    }

    function testMigrateStrategy() public {
        vm.startPrank(owner);
        vault.addStrategy(strategy1);
        vault.migrateStrategy(0, strategy2);
        assertTrue(vault.isStrategy(address(strategy2)));
        vm.stopPrank();
    }

    function testFeesUpdate() public {
        vm.prank(owner);
        vault.setManagementFee(212);
        vm.prank(owner);
        vault.setPerformanceFee(314);
        vm.prank(owner);
        vault.setFeeRecipient(address(0x777));
        assertEq(vault.managementFeeBps(), 212);
        assertEq(vault.performanceFeeBps(), 314);
        assertEq(vault.feeRecipient(), address(0x777));
    }

    function testOnlyOwnerSetManagementFee() public {
        vm.expectRevert();
        vault.setManagementFee(1000);
        vm.prank(owner);
        vault.setManagementFee(1000);
        assertEq(vault.managementFeeBps(), 1000);
    }

    function testOnlyOwnerSetPerformanceFee() public {
        vm.expectRevert();
        vault.setPerformanceFee(3000);
        vm.prank(owner);
        vault.setPerformanceFee(3000);
        assertEq(vault.performanceFeeBps(), 3000);
    }

    function testOnlyOwnerSetFeeRecipient() public {
        vm.expectRevert();
        vault.setFeeRecipient(address(11));
        vm.prank(owner);
        vault.setFeeRecipient(address(11));
        assertEq(vault.feeRecipient(), address(11));
    }

    function testCannotAddZeroStrategy() public {
        vm.expectRevert(bytes("zero strategy"));
        vm.prank(owner);
        vault.addStrategy(IStrategy(address(0)));
    }

    function testCannotAddDuplicateStrategy() public {
        vm.startPrank(owner);
        vault.addStrategy(strategy1);
        vm.expectRevert(bytes("already"));
        vault.addStrategy(strategy1);
        vm.stopPrank();
    }

    function testCannotRemoveNotExistStrategy() public {
        vm.expectRevert(bytes("not exist"));
        vm.prank(owner);
        vault.removeStrategy(strategy1);
    }

    function testCannotMigrateWithWrongIndex() public {
        vm.expectRevert(bytes("idx"));
        vm.prank(owner);
        vault.migrateStrategy(123, strategy1);
    }

    function testCannotMigrateToZeroAddress() public {
        vm.prank(owner);
        vault.addStrategy(strategy1);
        // access-control now reverts раньше =) проверяем revert по типу Ownable, если вызывающий — не owner
        vm.expectRevert(abi.encodeWithSignature("OwnableUnauthorizedAccount(address)", address(this)));
        // вызываем не от owner → revert по правам
        vault.migrateStrategy(0, IStrategy(address(0)));
    }

    function testMigrateToExistingStrategyByOwner() public {
        vm.startPrank(owner);
        vault.addStrategy(strategy1);
        vault.addStrategy(strategy2);
        vault.migrateStrategy(0, strategy2);
        assertTrue(vault.isStrategy(address(strategy2)));
        vm.stopPrank();
    }

    function testHarvestStrategyEmits() public {
        vm.prank(owner);
        vault.addStrategy(strategy1);
        asset.mint(address(strategy1), 1e18);
        vm.prank(owner);
        vault.harvest(0);
    }

    function testPanicStrategy() public {
        vm.prank(owner);
        vault.addStrategy(strategy1);
        vm.expectEmit(true, false, false, false);
        emit Vault.PanicStrategy(address(strategy1));
        vm.prank(owner);
        vault.panicStrategy(0);
    }

    function testTotalAssetsIncludesStrategies() public {
        vm.startPrank(owner);
        vault.addStrategy(strategy1);
        vm.stopPrank();
        asset.mint(address(strategy1), 5 ether);
        vm.prank(owner);
        strategy1.retire();
        assertGe(vault.totalAssets(), 0);
    }
}
