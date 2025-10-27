// SPDX-License-Identifier: MIT
pragma solidity ^0.8.19;

import "forge-std/Test.sol";
import "../src/Strategy.sol";
import {IERC20} from "lib/openzeppelin-contracts/contracts/interfaces/IERC20.sol";
import {ERC20} from "lib/openzeppelin-contracts/contracts/token/ERC20/ERC20.sol";

contract MockERC20 is ERC20 {
    constructor(string memory n, string memory s) ERC20(n, s) {}

    function mint(address to, uint256 amount) external {
        _mint(to, amount);
    }
}

contract StrategyTest is Test {
    Strategy strat;
    MockERC20 want;
    address vault = address(0xBEEF);
    address owner = address(0xABCD);
    address user = address(0x111);

    function setUp() public {
        want = new MockERC20("Want", "WNT");
        strat = new Strategy(want, vault, owner);
        want.mint(vault, 1000 ether);
    }

    function testDepositOnlyVault() public {
        vm.prank(user);
        vm.expectRevert(bytes("only vault"));
        strat.deposit(100);
        vm.prank(vault);
        strat.deposit(100);
        // событие не проверяется, т.к. нет transfer
    }

    function testWithdrawOnlyVault() public {
        vm.prank(user);
        vm.expectRevert(bytes("only vault"));
        strat.withdraw(100);
    }

    function testWithdrawReducesBalance() public {
        vm.startPrank(vault);
        want.mint(vault, 100);
        want.approve(address(strat), 100);
        strat.deposit(100);
        vm.stopPrank();
        vm.startPrank(vault);
        uint256 r = strat.withdraw(50);
        assertEq(r, 50);
        vm.stopPrank();
    }

    function testHarvestTransfersProfit() public {
        vm.startPrank(vault);
        want.mint(address(strat), 1e18);
        strat.deposit(10 ether);
        vm.stopPrank();
        vm.prank(owner);
        strat.harvest();
    }

    function testPanicPause() public {
        vm.prank(owner);
        strat.panic();
        assertTrue(strat.paused());
    }

    function testRetireTransfersAll() public {
        vm.startPrank(vault);
        want.mint(vault, 100);
        want.approve(address(strat), 100);
        strat.deposit(100);
        vm.stopPrank();
        vm.prank(owner);
        want.mint(address(strat), 100);
        strat.retire();
        assertEq(want.balanceOf(vault), 200);
    }

    function testOnlyOwnerCanPanic() public {
        vm.expectRevert();
        strat.panic();
        vm.prank(owner);
        strat.panic();
    }

    function testTotalAssets() public {
        vm.startPrank(vault);
        want.mint(vault, 33);
        want.approve(address(strat), 33);
        strat.deposit(33);
        vm.stopPrank();
        assertEq(strat.totalAssets(), 33);
    }
}
