//SPDX-License-Identifier: MIT
pragma solidity >=0.8.0 <0.9.0;

import { PredictionMarketToken } from "./PredictionMarketToken.sol";
import { Ownable } from "@openzeppelin/contracts/access/Ownable.sol";

contract PredictionMarket is Ownable {
    /////////////////
    /// Errors //////
    /////////////////

    error PredictionMarket__MustProvideETHForInitialLiquidity();
    error PredictionMarket__InvalidProbability();
    error PredictionMarket__PredictionAlreadyReported();
    error PredictionMarket__OnlyOracleCanReport();
    error PredictionMarket__OwnerCannotCall();
    error PredictionMarket__PredictionNotReported();
    error PredictionMarket__InsufficientWinningTokens();
    error PredictionMarket__AmountMustBeGreaterThanZero();
    error PredictionMarket__MustSendExactETHAmount();
    error PredictionMarket__InsufficientTokenReserve(Outcome _outcome, uint256 _amountToken);
    error PredictionMarket__TokenTransferFailed();
    error PredictionMarket__ETHTransferFailed();
    error PredictionMarket__InsufficientBalance(uint256 _tradingAmount, uint256 _userBalance);
    error PredictionMarket__InsufficientAllowance(uint256 _tradingAmount, uint256 _allowance);
    error PredictionMarket__InsufficientLiquidity();
    error PredictionMarket__InvalidPercentageToLock();

    //////////////////////////
    /// State Variables //////
    //////////////////////////

    enum Outcome {
        YES,
        NO
    }

    uint256 private constant PRECISION = 1e18;

    /// Checkpoint 2 ///
        // Immutable variables
    address public immutable i_oracle;
    uint256 public immutable i_initialTokenValue;
    uint256 public immutable i_initialYesProbability;
    uint256 public immutable i_percentageLocked;
    
    // State variables (string cannot be immutable)
    string public s_question;
    
    // State variables that can change
    uint256 public s_ethCollateral;
    uint256 public s_lpTradingRevenue;

    /// Checkpoint 3 ///
    // Token contracts
    PredictionMarketToken public immutable i_yesToken;
    PredictionMarketToken public immutable i_noToken;

    /// Checkpoint 5 ///
    // Oracle state
    bool public s_isReported;
    PredictionMarketToken public s_winningToken;

    /////////////////////////
    /// Events //////
    /////////////////////////

    event TokensPurchased(address indexed buyer, Outcome outcome, uint256 amount, uint256 ethAmount);
    event TokensSold(address indexed seller, Outcome outcome, uint256 amount, uint256 ethAmount);
    event WinningTokensRedeemed(address indexed redeemer, uint256 amount, uint256 ethAmount);
    event MarketReported(address indexed oracle, Outcome winningOutcome, address winningToken);
    event MarketResolved(address indexed resolver, uint256 totalEthToSend);
    event LiquidityAdded(address indexed provider, uint256 ethAmount, uint256 tokensAmount);
    event LiquidityRemoved(address indexed provider, uint256 ethAmount, uint256 tokensAmount);

    /////////////////
    /// Modifiers ///
    /////////////////

    /// Checkpoint 5 ///
    modifier predictionNotReported() {
        if (s_isReported) {
            revert PredictionMarket__PredictionAlreadyReported();
        }
        _;
    }

    /// Checkpoint 6 ///

    /// Checkpoint 8 ///
    modifier amountMustBeGreaterThanZero(uint256 _amount) {
        if (_amount == 0) {
            revert PredictionMarket__AmountMustBeGreaterThanZero();
        }
        _;
    }
    
    modifier ownerCannotCall() {
        if (msg.sender == owner()) {
            revert PredictionMarket__OwnerCannotCall();
        }
        _;
    }
    
    modifier predictionReported() {
        if (!s_isReported) {
            revert PredictionMarket__PredictionNotReported();
        }
        _;
    }

    //////////////////
    ////Constructor///
    //////////////////

    constructor(
        address _liquidityProvider,
        address _oracle,
        string memory _question,
        uint256 _initialTokenValue,
        uint8 _initialYesProbability,
        uint8 _percentageToLock
    ) payable Ownable(_liquidityProvider) {
        /// Checkpoint 2 ////
        // Validate inputs
        if (msg.value == 0) {
            revert PredictionMarket__MustProvideETHForInitialLiquidity();
        }
        if (_initialYesProbability == 0 || _initialYesProbability >= 100) {
            revert PredictionMarket__InvalidProbability();
        }
        if (_percentageToLock == 0 || _percentageToLock >= 100) {
            revert PredictionMarket__InvalidPercentageToLock();
        }
        
        // Set immutable variables
        i_oracle = _oracle;
        s_question = _question;
        i_initialTokenValue = _initialTokenValue;
        i_initialYesProbability = _initialYesProbability;
        i_percentageLocked = _percentageToLock;
        
        // Initialize state variables
        s_ethCollateral = msg.value;
        s_lpTradingRevenue = 0;
        
        /// Checkpoint 3 ////
        // Calculate initial token amount with proper precision
        // msg.value is in wei, _initialTokenValue is also in wei
        // Result should maintain 18 decimal precision
        uint256 initialTokenAmount = (msg.value * 1e18) / _initialTokenValue;
        
        // Deploy Yes and No token contracts with full initial supply
        i_yesToken = new PredictionMarketToken("Yes", "Y", _liquidityProvider, initialTokenAmount);
        i_noToken = new PredictionMarketToken("No", "N", _liquidityProvider, initialTokenAmount);
        
        // Calculate locked token amounts based on probability and percentage to lock
        uint256 lockedYes = (initialTokenAmount * _initialYesProbability * _percentageToLock * 2) / 10000;
        uint256 lockedNo = (initialTokenAmount * (100 - _initialYesProbability) * _percentageToLock * 2) / 10000;
        
        // Transfer locked tokens from this contract to the liquidity provider
        // (tokens are initially minted to this contract via PredictionMarketToken constructor)
        i_yesToken.transfer(_liquidityProvider, lockedYes);
        i_noToken.transfer(_liquidityProvider, lockedNo);
    }

    /////////////////
    /// Functions ///
    /////////////////

    /**
     * @notice Add liquidity to the prediction market and mint tokens
     * @dev Only the owner can add liquidity and only if the prediction is not reported
     */
    function addLiquidity() external payable onlyOwner predictionNotReported {
        //// Checkpoint 4 ////
        // Validate input
        if (msg.value == 0) {
            revert PredictionMarket__AmountMustBeGreaterThanZero();
        }
        
        // Calculate how many tokens to mint based on ETH sent
        uint256 tokensToMint = (msg.value * 1e18) / i_initialTokenValue;
        
        // Update state
        s_ethCollateral += msg.value;
        
        // Mint tokens to this contract
        i_yesToken.mint(address(this), tokensToMint);
        i_noToken.mint(address(this), tokensToMint);
        
        // Emit event
        emit LiquidityAdded(msg.sender, msg.value, tokensToMint);
    }

    /**
     * @notice Remove liquidity from the prediction market and burn respective tokens, if you remove liquidity before prediction ends you got no share of lpReserve
     * @dev Only the owner can remove liquidity and only if the prediction is not reported
     * @param _ethToWithdraw Amount of ETH to withdraw from liquidity pool
     */
    function removeLiquidity(uint256 _ethToWithdraw) external onlyOwner predictionNotReported {
        //// Checkpoint 4 ////
        // Validate input
        if (_ethToWithdraw == 0) {
            revert PredictionMarket__AmountMustBeGreaterThanZero();
        }
        
        // Calculate how many tokens to burn based on ETH to withdraw
        uint256 tokensToBurn = (_ethToWithdraw * 1e18) / i_initialTokenValue;
        
        // Check if we have enough tokens in the contract
        if (i_yesToken.balanceOf(address(this)) < tokensToBurn) {
            revert PredictionMarket__InsufficientTokenReserve(Outcome.YES, tokensToBurn);
        }
        if (i_noToken.balanceOf(address(this)) < tokensToBurn) {
            revert PredictionMarket__InsufficientTokenReserve(Outcome.NO, tokensToBurn);
        }
        
        // Check if we have enough ETH collateral
        if (s_ethCollateral < _ethToWithdraw) {
            revert PredictionMarket__InsufficientLiquidity();
        }
        
        // Update state
        s_ethCollateral -= _ethToWithdraw;
        
        // Burn tokens from this contract
        i_yesToken.burn(address(this), tokensToBurn);
        i_noToken.burn(address(this), tokensToBurn);
        
        // Transfer ETH to owner
        (bool success, ) = payable(msg.sender).call{value: _ethToWithdraw}("");
        if (!success) {
            revert PredictionMarket__ETHTransferFailed();
        }
        
        // Emit event
        emit LiquidityRemoved(msg.sender, _ethToWithdraw, tokensToBurn);
    }

    /**
     * @notice Report the winning outcome for the prediction
     * @dev Only the oracle can report the winning outcome and only if the prediction is not reported
     * @param _winningOutcome The winning outcome (YES or NO)
     */
    function report(Outcome _winningOutcome) external predictionNotReported {
        //// Checkpoint 5 ////
        // Validate that only oracle can report
        if (msg.sender != i_oracle) {
            revert PredictionMarket__OnlyOracleCanReport();
        }
        
        // Set the winning token based on outcome
        if (_winningOutcome == Outcome.YES) {
            s_winningToken = i_yesToken;
        } else {
            s_winningToken = i_noToken;
        }
        
        // Mark prediction as reported
        s_isReported = true;
        
        // Emit event
        emit MarketReported(msg.sender, _winningOutcome, address(s_winningToken));
    }

    /**
     * @notice Owner of contract can redeem winning tokens held by the contract after prediction is resolved and get ETH from the contract including LP revenue and collateral back
     * @dev Only callable by the owner and only if the prediction is resolved
     * @return ethRedeemed The amount of ETH redeemed
     */
    function resolveMarketAndWithdraw() external onlyOwner returns (uint256 ethRedeemed) {
        /// Checkpoint 6 ////
        // Check if prediction has been reported
        if (!s_isReported) {
            revert PredictionMarket__PredictionNotReported();
        }
        
        // Get the amount of winning tokens held by the contract
        uint256 winningTokensInContract = s_winningToken.balanceOf(address(this));
        
        // Calculate ETH equivalent of winning tokens
        uint256 ethFromWinningTokens = (winningTokensInContract * i_initialTokenValue) / PRECISION;
        
        // Total ETH to send = ETH from winning tokens + trading revenue
        ethRedeemed = ethFromWinningTokens + s_lpTradingRevenue;
        
        // Burn all winning tokens held by the contract
        if (winningTokensInContract > 0) {
            s_winningToken.burn(address(this), winningTokensInContract);
        }
        
        // Reset trading revenue (it's being withdrawn)
        s_lpTradingRevenue = 0;
        
        // Transfer ETH to owner
        (bool success, ) = payable(msg.sender).call{value: ethRedeemed}("");
        if (!success) {
            revert PredictionMarket__ETHTransferFailed();
        }
        
        // Emit event
        emit MarketResolved(msg.sender, ethRedeemed);
    }

    /**
     * @notice Buy prediction outcome tokens with ETH, need to call priceInETH function first to get right amount of tokens to buy
     * @param _outcome The possible outcome (YES or NO) to buy tokens for
     * @param _amountTokenToBuy Amount of tokens to purchase
     */
    function buyTokensWithETH(Outcome _outcome, uint256 _amountTokenToBuy) 
        external 
        payable 
        predictionNotReported
        amountMustBeGreaterThanZero(_amountTokenToBuy)
        ownerCannotCall
    {
        /// Checkpoint 8 ////
        // Get the correct price for this purchase
        uint256 requiredEthAmount = getBuyPriceInEth(_outcome, _amountTokenToBuy);
        
        // Check if exact ETH amount was sent
        if (msg.value != requiredEthAmount) {
            revert PredictionMarket__MustSendExactETHAmount();
        }
        
        // Check if contract has enough tokens
        (uint256 currentTokenReserve, ) = _getCurrentReserves(_outcome);
        if (currentTokenReserve < _amountTokenToBuy) {
            revert PredictionMarket__InsufficientLiquidity();
        }
        
        // Update trading revenue (LP gets the ETH)
        s_lpTradingRevenue += msg.value;
        
        // Transfer tokens to buyer
        PredictionMarketToken targetToken = (_outcome == Outcome.YES) ? i_yesToken : i_noToken;
        targetToken.transfer(msg.sender, _amountTokenToBuy);
        
        // Emit event
        emit TokensPurchased(msg.sender, _outcome, _amountTokenToBuy, msg.value);
    }

    /**
     * @notice Sell prediction outcome tokens for ETH, need to call priceInETH function first to get right amount of tokens to buy
     * @param _outcome The possible outcome (YES or NO) to sell tokens for
     * @param _tradingAmount The amount of tokens to sell
     */
    function sellTokensForEth(Outcome _outcome, uint256 _tradingAmount)
        external
        predictionNotReported
        amountMustBeGreaterThanZero(_tradingAmount)
        ownerCannotCall
    {
        /// Checkpoint 8 ////
        PredictionMarketToken targetToken = (_outcome == Outcome.YES) ? i_yesToken : i_noToken;
        
        // Check if user has enough tokens
        uint256 userBalance = targetToken.balanceOf(msg.sender);
        if (userBalance < _tradingAmount) {
            revert PredictionMarket__InsufficientBalance(_tradingAmount, userBalance);
        }
        
        // Check if user has approved the contract
        uint256 allowance = targetToken.allowance(msg.sender, address(this));
        if (allowance < _tradingAmount) {
            revert PredictionMarket__InsufficientAllowance(_tradingAmount, allowance);
        }
        
        // Get the ETH amount user should receive
        uint256 ethToSend = getSellPriceInEth(_outcome, _tradingAmount);
        
        // Check if contract has enough ETH (from trading revenue)
        if (s_lpTradingRevenue < ethToSend) {
            revert PredictionMarket__InsufficientLiquidity();
        }
        
        // Update trading revenue (subtract the ETH being sent)
        s_lpTradingRevenue -= ethToSend;
        
        // Transfer tokens from user to contract
        targetToken.transferFrom(msg.sender, address(this), _tradingAmount);
        
        // Transfer ETH to user
        (bool success, ) = payable(msg.sender).call{value: ethToSend}("");
        if (!success) {
            revert PredictionMarket__ETHTransferFailed();
        }
        
        // Emit event
        emit TokensSold(msg.sender, _outcome, _tradingAmount, ethToSend);
    }

    /**
     * @notice Redeem winning tokens for ETH after prediction is resolved, winning tokens are burned and user receives ETH
     * @dev Only if the prediction is resolved
     * @param _amount The amount of winning tokens to redeem
     */
    function redeemWinningTokens(uint256 _amount) 
        external
        predictionReported
        amountMustBeGreaterThanZero(_amount)
        ownerCannotCall
    {
        /// Checkpoint 9 ////
        // Check if user has enough winning tokens
        uint256 userWinningTokens = s_winningToken.balanceOf(msg.sender);
        if (userWinningTokens < _amount) {
            revert PredictionMarket__InsufficientWinningTokens();
        }
        
        // Calculate ETH to pay out
        uint256 ethToReceive = (_amount * i_initialTokenValue) / PRECISION;
        
        // Check if contract has enough ETH collateral
        if (s_ethCollateral < ethToReceive) {
            revert PredictionMarket__InsufficientLiquidity();
        }
        
        // Update collateral
        s_ethCollateral -= ethToReceive;
        
        // Burn winning tokens directly from user (no need for approval)
        s_winningToken.burn(msg.sender, _amount);
        
        // Transfer ETH to user
        (bool success, ) = payable(msg.sender).call{value: ethToReceive}("");
        if (!success) {
            revert PredictionMarket__ETHTransferFailed();
        }
        
        // Emit event
        emit WinningTokensRedeemed(msg.sender, _amount, ethToReceive);
    }

    /**
     * @notice Calculate the total ETH price for buying tokens
     * @param _outcome The possible outcome (YES or NO) to buy tokens for
     * @param _tradingAmount The amount of tokens to buy
     * @return The total ETH price
     */
    function getBuyPriceInEth(Outcome _outcome, uint256 _tradingAmount) public view returns (uint256) {
        /// Checkpoint 7 ////
        return _calculatePriceInEth(_outcome, _tradingAmount, false);
    }

    /**
     * @notice Calculate the total ETH price for selling tokens
     * @param _outcome The possible outcome (YES or NO) to sell tokens for
     * @param _tradingAmount The amount of tokens to sell
     * @return The total ETH price
     */
    function getSellPriceInEth(Outcome _outcome, uint256 _tradingAmount) public view returns (uint256) {
        /// Checkpoint 7 ////
        return _calculatePriceInEth(_outcome, _tradingAmount, true);
    }

    /////////////////////////
    /// Helper Functions ///
    ////////////////////////

    /**
     * @dev Internal helper to calculate ETH price for both buying and selling
     * @param _outcome The possible outcome (YES or NO)
     * @param _tradingAmount The amount of tokens
     * @param _isSelling Whether this is a sell calculation
     */
    function _calculatePriceInEth(
        Outcome _outcome,
        uint256 _tradingAmount,
        bool _isSelling
    ) private view returns (uint256) {
        /// Checkpoint 7 ////
        // Get current reserves (target token reserve, other token reserve)
        (uint256 currentTokenReserve, uint256 otherTokenReserve) = _getCurrentReserves(_outcome);
        
        // Check if there's enough liquidity
        if (!_isSelling && currentTokenReserve < _tradingAmount) {
            revert PredictionMarket__InsufficientLiquidity();
        }
        
        // Calculate initial token amount from total supply
        uint256 initialTokenAmount = _outcome == Outcome.YES ? 
            i_yesToken.totalSupply() : i_noToken.totalSupply();
        
        // Calculate tokens sold BEFORE trade
        uint256 currentTokenSoldBefore = initialTokenAmount - currentTokenReserve;
        uint256 otherTokenSold = _outcome == Outcome.YES ? 
            i_noToken.totalSupply() - i_noToken.balanceOf(address(this)) :
            i_yesToken.totalSupply() - i_yesToken.balanceOf(address(this));
        uint256 totalTokensSoldBefore = currentTokenSoldBefore + otherTokenSold;
        
        // Calculate probability BEFORE trade
        uint256 probabilityBefore = _calculateProbability(currentTokenSoldBefore, totalTokensSoldBefore);
        
        // Calculate tokens sold AFTER trade
        uint256 currentTokenSoldAfter;
        uint256 totalTokensSoldAfter;
        
        if (_isSelling) {
            currentTokenSoldAfter = currentTokenSoldBefore - _tradingAmount;
            totalTokensSoldAfter = totalTokensSoldBefore - _tradingAmount;
        } else {
            currentTokenSoldAfter = currentTokenSoldBefore + _tradingAmount;
            totalTokensSoldAfter = totalTokensSoldBefore + _tradingAmount;
        }
        
        // Calculate probability AFTER trade
        uint256 probabilityAfter = _calculateProbability(currentTokenSoldAfter, totalTokensSoldAfter);
        
        // Calculate average probability
        uint256 probabilityAvg = (probabilityBefore + probabilityAfter) / 2;
        
        // Calculate price: initialTokenValue * probabilityAvg * tradingAmount
        return (i_initialTokenValue * probabilityAvg * _tradingAmount) / (PRECISION * PRECISION);
    }

    /**
     * @dev Internal helper to get the current reserves of the tokens
     * @param _outcome The possible outcome (YES or NO)
     * @return The current reserves of the tokens
     */
    function _getCurrentReserves(Outcome _outcome) private view returns (uint256, uint256) {
        /// Checkpoint 7 ////
        uint256 yesTokenReserve = i_yesToken.balanceOf(address(this));
        uint256 noTokenReserve = i_noToken.balanceOf(address(this));
        
        if (_outcome == Outcome.YES) {
            return (yesTokenReserve, noTokenReserve);
        } else {
            return (noTokenReserve, yesTokenReserve);
        }
    }

    /**
     * @dev Internal helper to calculate the probability of the tokens
     * @param tokensSold The number of tokens sold
     * @param totalSold The total number of tokens sold
     * @return The probability of the tokens
     */
    function _calculateProbability(uint256 tokensSold, uint256 totalSold) private pure returns (uint256) {
        /// Checkpoint 7 ////
        if (totalSold == 0) {
            return PRECISION / 2; // 50% if no tokens sold
        }
        return (tokensSold * PRECISION) / totalSold;
    }

    /////////////////////////
    /// Getter Functions ///
    ////////////////////////

    /**
     * @notice Get the prediction details
     */
    function getPrediction()
        external
        view
        returns (
            string memory question,
            string memory outcome1,
            string memory outcome2,
            address oracle,
            uint256 initialTokenValue,
            uint256 yesTokenReserve,
            uint256 noTokenReserve,
            bool isReported,
            address yesToken,
            address noToken,
            address winningToken,
            uint256 ethCollateral,
            uint256 lpTradingRevenue,
            address predictionMarketOwner,
            uint256 initialProbability,
            uint256 percentageLocked
        )
    {
        /// Checkpoint 3 ////
        oracle = i_oracle;
        initialTokenValue = i_initialTokenValue;
        percentageLocked = i_percentageLocked;
        initialProbability = i_initialYesProbability;
        question = s_question;
        ethCollateral = s_ethCollateral;
        lpTradingRevenue = s_lpTradingRevenue;
        predictionMarketOwner = owner();
        yesToken = address(i_yesToken);
        noToken = address(i_noToken);
        outcome1 = i_yesToken.name();
        outcome2 = i_noToken.name();
        yesTokenReserve = i_yesToken.balanceOf(address(this));
        noTokenReserve = i_noToken.balanceOf(address(this));
        /// Checkpoint 5 ////
        isReported = s_isReported;
        winningToken = address(s_winningToken);
    }
}
