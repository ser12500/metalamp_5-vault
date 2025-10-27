// SPDX-License-Identifier: MIT
pragma solidity ^0.8.19;

import {ERC4626} from "lib/openzeppelin-contracts/contracts/token/ERC20/extensions/ERC4626.sol";
import {SafeERC20} from "lib/openzeppelin-contracts/contracts/token/ERC20/utils/SafeERC20.sol";
import {ReentrancyGuard} from "lib/openzeppelin-contracts/contracts/utils/ReentrancyGuard.sol";
import {Ownable} from "lib/openzeppelin-contracts/contracts/access/Ownable.sol";
import {ERC20} from "lib/openzeppelin-contracts/contracts/token/ERC20/ERC20.sol";

import "./IStrategy.sol";

contract Vault is ERC4626, ReentrancyGuard, Ownable {
    using SafeERC20 for IERC20;

    uint256 public constant BPS_DENOM = 10_000;
    // IERC20 public immutable assetToken; // Removed as per edit hint

    // Fees
    uint256 public managementFeeBps; // annual, in bps (e.g. 100 = 1%)
    uint256 public performanceFeeBps; // in bps (e.g. 50 = 0.5%)
    address public feeRecipient;

    // Strategies
    IStrategy[] public strategies;
    mapping(address => bool) public isStrategy;

    // accounting for management fee time calc
    uint256 public lastManagementFeeTimestamp;
    // snapshot total assets to calculate profit since last harvest
    uint256 public lastTotalAssetsSnapshot;

    event StrategyAdded(address indexed strategy);
    event StrategyRemoved(address indexed strategy);
    event StrategyHarvested(address indexed strategy, uint256 profit, uint256 managementFee, uint256 performanceFee);
    event ManagementFeeUpdated(uint256 newBps);
    event PerformanceFeeUpdated(uint256 newBps);
    event FeeRecipientUpdated(address newRecipient);
    event PanicStrategy(address indexed strategy);
    event MigrateStrategy(address indexed oldStrategy, address indexed newStrategy);

    modifier onlyStrategy() {
        require(isStrategy[msg.sender], "Vault: caller-not-strategy");
        _;
    }

    constructor(IERC20 asset_, string memory name_, string memory symbol_, address initialOwner)
        ERC20(name_, symbol_)
        ERC4626(asset_)
        Ownable(initialOwner)
    {
        managementFeeBps = 0;
        performanceFeeBps = 0;
        feeRecipient = initialOwner;
        lastManagementFeeTimestamp = block.timestamp;
        lastTotalAssetsSnapshot = totalAssets();
    }

    /// @notice total assets including those deployed in strategies
    function totalAssets() public view override returns (uint256) {
        uint256 local = IERC20(asset()).balanceOf(address(this));
        uint256 _strategies = strategies.length;
        for (uint256 i = 0; i < _strategies; ++i) {
            local += strategies[i].totalAssets();
        }
        return local;
    }

    /// @notice Add a strategy (only owner)
    function addStrategy(IStrategy _strategy) public onlyOwner {
        require(address(_strategy) != address(0), "zero strategy");
        require(!isStrategy[address(_strategy)], "already");
        strategies.push(_strategy);
        isStrategy[address(_strategy)] = true;
        emit StrategyAdded(address(_strategy));
    }

    /// @notice Remove strategy (only owner) - strategy must be empty or migrated beforehand
    function removeStrategy(IStrategy _strategy) external onlyOwner {
        require(isStrategy[address(_strategy)], "not exist");
        // find & remove
        uint256 idx = type(uint256).max;
        for (uint256 i = 0; i < strategies.length; ++i) {
            if (address(strategies[i]) == address(_strategy)) {
                idx = i;
                break;
            }
        }
        require(idx != type(uint256).max, "not found");
        // swap remove
        strategies[idx] = strategies[strategies.length - 1];
        strategies.pop();
        isStrategy[address(_strategy)] = false;
        emit StrategyRemoved(address(_strategy));
    }

    /// @notice Deploy free assets in vault to a strategy
    function earn(uint256 _strategyIndex, uint256 amount) external nonReentrant onlyOwner {
        require(_strategyIndex < strategies.length, "idx");
        require(amount > 0, "amount=0");
        // transfer asset to strategy
        IERC20(asset()).safeTransfer(address(strategies[_strategyIndex]), amount);
        strategies[_strategyIndex].deposit(amount);
    }

    /// @notice Called by owner to harvest from strategy i (collect rewards -> vault)
    /// After harvest, calculate fees (management + performance) and transfer feeRecipient.
    function harvest(uint256 _strategyIndex) external nonReentrant onlyOwner {
        require(_strategyIndex < strategies.length, "idx");
        IStrategy strat = strategies[_strategyIndex];

        // call harvest in strategy: strategy should move rewards to vault (asset)
        uint256 pre = totalAssets();
        uint256 returned = strat.harvest(); // should transfer realized profit into vault (asset)
        uint256 post = totalAssets();

        // profit = post - pre (should be >= returned)
        uint256 profit = 0;
        if (post > pre) {
            profit = post - pre;
        } else {
            profit = 0;
        }

        // management fee: based on total managed assets and time passed
        uint256 timeElapsed = block.timestamp - lastManagementFeeTimestamp;
        uint256 totalManaged = post; // total after harvest
        uint256 managementFee = 0;
        if (timeElapsed > 0 && managementFeeBps > 0 && totalManaged > 0) {
            // annualized pro-rata: totalManaged * managementFeeBps * timeElapsed / (BPS_DENOM * 365 days)
            managementFee = (totalManaged * managementFeeBps * timeElapsed) / (BPS_DENOM * 365 days);
        }

        // performance fee: on profit only
        uint256 performanceFee = 0;
        if (performanceFeeBps > 0 && profit > 0) {
            performanceFee = (profit * performanceFeeBps) / BPS_DENOM;
        }

        // Ensure total fee doesn't exceed profit (per TЗ — performance fee only on profit; management fee on total but if it would make strategy negative, cap)
        uint256 totalFee = managementFee + performanceFee;
        if (totalFee > profit) {
            // cap management fee so that totalFee == profit (do not create artificial loss)
            if (performanceFee >= profit) {
                // prefer to keep performance fee; zero management
                managementFee = 0;
                performanceFee = profit;
            } else {
                managementFee = profit - performanceFee;
            }
            totalFee = managementFee + performanceFee;
        }

        // transfer fees (vault must have assets available)
        if (totalFee > 0) {
            uint256 vaultBal = IERC20(asset()).balanceOf(address(this));
            // If vault doesn't have enough (because assets on strategies), try to withdraw from strategy
            if (vaultBal < totalFee) {
                uint256 need = totalFee - vaultBal;
                // Request withdrawal from strategy
                strat.withdraw(need);
            }
            // After withdraw attempt, transfer to feeRecipient
            IERC20(asset()).safeTransfer(feeRecipient, totalFee);
        }

        // update times/snapshot
        lastManagementFeeTimestamp = block.timestamp;
        lastTotalAssetsSnapshot = totalAssets();

        emit StrategyHarvested(address(strat), profit, managementFee, performanceFee);
    }

    /// @notice Emergency: panic strategy - owner calls strategy.panic() which should withdraw everything to vault
    function panicStrategy(uint256 _strategyIndex) external onlyOwner {
        require(_strategyIndex < strategies.length, "idx");
        IStrategy strat = strategies[_strategyIndex];
        strat.panic();
        emit PanicStrategy(address(strat));
    }

    /// @notice Migrate funds from old strategy to new one
    function migrateStrategy(uint256 _strategyIndex, IStrategy _newStrategy) external onlyOwner {
        require(_strategyIndex < strategies.length, "idx");
        require(address(_newStrategy) != address(0), "zero new");
        IStrategy old = strategies[_strategyIndex];
        // new strategy added to registry if needed
        if (!isStrategy[address(_newStrategy)]) {
            addStrategy(_newStrategy);
        }
        // call old.retire() - old should withdraw funds to vault
        old.retire();
        // transfer vault assets to new strategy and call deposit (owner chooses amount)
        emit MigrateStrategy(address(old), address(_newStrategy));
    }

    // configuration
    function setManagementFee(uint256 _bps) external onlyOwner {
        managementFeeBps = _bps;
        emit ManagementFeeUpdated(_bps);
    }

    function setPerformanceFee(uint256 _bps) external onlyOwner {
        performanceFeeBps = _bps;
        emit PerformanceFeeUpdated(_bps);
    }

    function setFeeRecipient(address _recipient) external onlyOwner {
        require(_recipient != address(0), "zero");
        feeRecipient = _recipient;
        emit FeeRecipientUpdated(_recipient);
    }

    // override deposit/withdraw hooks if need extra checks (we keep default ERC4626 behaviour)
    // but protect redeem/withdraw with reentrancy
    function withdraw(uint256 assets, address receiver, address owner_)
        public
        override
        nonReentrant
        returns (uint256)
    {
        // If vault doesn't have enough assets, request from strategies
        uint256 vaultBal = IERC20(asset()).balanceOf(address(this));
        if (vaultBal < assets) {
            uint256 need = assets - vaultBal;
            // iterate strategies and withdraw needed amounts (simple strategy: withdraw from last to first)
            for (uint256 i = strategies.length; i > 0 && need > 0;) {
                i--;
                IStrategy s = strategies[i];
                uint256 got = s.withdraw(need);
                if (got >= need) {
                    need = 0;
                    break;
                } else {
                    need -= got;
                }
            }
        }
        // now call ERC4626 withdraw
        return super.withdraw(assets, receiver, owner_);
    }

    // same for redeem
    function redeem(uint256 shares, address receiver, address owner_) public override nonReentrant returns (uint256) {
        // calculate assets to return
        uint256 assetsToReturn = convertToAssets(shares);
        uint256 vaultBal = IERC20(asset()).balanceOf(address(this));
        if (vaultBal < assetsToReturn) {
            uint256 need = assetsToReturn - vaultBal;
            for (uint256 i = strategies.length; i > 0 && need > 0;) {
                i--;
                IStrategy s = strategies[i];
                uint256 got = s.withdraw(need);
                if (got >= need) {
                    need = 0;
                    break;
                } else {
                    need -= got;
                }
            }
        }
        return super.redeem(shares, receiver, owner_);
    }
}
