// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import { FHE, euint32, ebool } from "@fhevm/solidity/lib/FHE.sol";
import { SepoliaConfig } from "@fhevm/solidity/config/ZamaConfig.sol";

contract EncryptedFeedbackSystem is SepoliaConfig {
    struct EncryptedFeedback {
        uint256 id;
        euint32 encryptedTitle;
        euint32 encryptedMessage;
        euint32 encryptedCategory;
        uint256 timestamp;
    }

    struct DecryptedFeedback {
        string title;
        string message;
        string category;
        bool isRevealed;
    }

    uint256 public feedbackCount;
    mapping(uint256 => EncryptedFeedback) public encryptedFeedbacks;
    mapping(uint256 => DecryptedFeedback) public decryptedFeedbacks;

    mapping(string => euint32) private encryptedCategoryCounts;
    string[] private categoryList;

    mapping(uint256 => uint256) private requestToFeedbackId;

    event FeedbackSubmitted(uint256 indexed id, uint256 timestamp);
    event DecryptionRequested(uint256 indexed id);
    event FeedbackDecrypted(uint256 indexed id);

    modifier onlySender(uint256 feedbackId) {
        _;
    }

    function submitEncryptedFeedback(
        euint32 encryptedTitle,
        euint32 encryptedMessage,
        euint32 encryptedCategory
    ) public {
        feedbackCount += 1;
        uint256 newId = feedbackCount;

        encryptedFeedbacks[newId] = EncryptedFeedback({
            id: newId,
            encryptedTitle: encryptedTitle,
            encryptedMessage: encryptedMessage,
            encryptedCategory: encryptedCategory,
            timestamp: block.timestamp
        });

        decryptedFeedbacks[newId] = DecryptedFeedback({
            title: "",
            message: "",
            category: "",
            isRevealed: false
        });

        emit FeedbackSubmitted(newId, block.timestamp);
    }

    function requestFeedbackDecryption(uint256 feedbackId) public onlySender(feedbackId) {
        EncryptedFeedback storage feedback = encryptedFeedbacks[feedbackId];
        require(!decryptedFeedbacks[feedbackId].isRevealed, "Already decrypted");

        bytes32[] memory ciphertexts = new bytes32[](3);
        ciphertexts[0] = FHE.toBytes32(feedback.encryptedTitle);
        ciphertexts[1] = FHE.toBytes32(feedback.encryptedMessage);
        ciphertexts[2] = FHE.toBytes32(feedback.encryptedCategory);

        uint256 reqId = FHE.requestDecryption(ciphertexts, this.decryptFeedback.selector);
        requestToFeedbackId[reqId] = feedbackId;

        emit DecryptionRequested(feedbackId);
    }

    function decryptFeedback(
        uint256 requestId,
        bytes memory cleartexts,
        bytes memory proof
    ) public {
        uint256 feedbackId = requestToFeedbackId[requestId];
        require(feedbackId != 0, "Invalid request");

        EncryptedFeedback storage eFeedback = encryptedFeedbacks[feedbackId];
        DecryptedFeedback storage dFeedback = decryptedFeedbacks[feedbackId];
        require(!dFeedback.isRevealed, "Already decrypted");

        FHE.checkSignatures(requestId, cleartexts, proof);

        string[] memory results = abi.decode(cleartexts, (string[]));

        dFeedback.title = results[0];
        dFeedback.message = results[1];
        dFeedback.category = results[2];
        dFeedback.isRevealed = true;

        if (!FHE.isInitialized(encryptedCategoryCounts[dFeedback.category])) {
            encryptedCategoryCounts[dFeedback.category] = FHE.asEuint32(0);
            categoryList.push(dFeedback.category);
        }
        encryptedCategoryCounts[dFeedback.category] = FHE.add(
            encryptedCategoryCounts[dFeedback.category],
            FHE.asEuint32(1)
        );

        emit FeedbackDecrypted(feedbackId);
    }

    function getDecryptedFeedback(uint256 feedbackId) public view returns (
        string memory title,
        string memory message,
        string memory category,
        bool isRevealed
    ) {
        DecryptedFeedback storage f = decryptedFeedbacks[feedbackId];
        return (f.title, f.message, f.category, f.isRevealed);
    }

    function getEncryptedCategoryCount(string memory category) public view returns (euint32) {
        return encryptedCategoryCounts[category];
    }

    function requestCategoryDecryption(string memory category) public {
        euint32 count = encryptedCategoryCounts[category];
        require(FHE.isInitialized(count), "Category not found");

        bytes32[] memory ciphertexts = new bytes32[](1);
        ciphertexts[0] = FHE.toBytes32(count);

        uint256 reqId = FHE.requestDecryption(ciphertexts, this.decryptCategoryCount.selector);
        requestToFeedbackId[reqId] = bytes32ToUint(keccak256(abi.encodePacked(category)));
    }

    function decryptCategoryCount(
        uint256 requestId,
        bytes memory cleartexts,
        bytes memory proof
    ) public {
        uint256 categoryHash = requestToFeedbackId[requestId];
        string memory category = getCategoryFromHash(categoryHash);

        FHE.checkSignatures(requestId, cleartexts, proof);

        uint32 count = abi.decode(cleartexts, (uint32));
    }

    function bytes32ToUint(bytes32 b) private pure returns (uint256) {
        return uint256(b);
    }

    function getCategoryFromHash(uint256 hash) private view returns (string memory) {
        for (uint i = 0; i < categoryList.length; i++) {
            if (bytes32ToUint(keccak256(abi.encodePacked(categoryList[i]))) == hash) {
                return categoryList[i];
            }
        }
        revert("Category not found");
    }
}
