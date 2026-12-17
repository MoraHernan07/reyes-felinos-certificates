// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {ERC721} from "@openzeppelin/contracts/token/ERC721/ERC721.sol";
import {Base64} from "@openzeppelin/contracts/utils/Base64.sol";
import {Strings} from "@openzeppelin/contracts/utils/Strings.sol";

/// @title Reyes Felinos - Certificate of Authenticity
/// @notice One ERC-721 per delivered cat. Non-upgradeable. Minted to a custody
///         wallet; ownership of the certificate is proven by the printed letter,
///         whose code is stored here only as a keccak256 hash.
/// @dev    All admins are equal (no single owner). Tokens are non-transferable
///         except by an admin. No personal data of families is ever stored.
contract ReyesFelinosCertificate is ERC721 {
    using Strings for uint256;

    // ───────────────────────── Types ─────────────────────────

    enum Status {
        None, // never issued
        Valid,
        Revoked,
        Burned
    }

    struct Cat {
        string name;
        string breed;
        string sex;
        uint64 birthDate; // unix seconds
        string color;
        string registry; // TICA / WCF
        string sire;
        string dam;
    }

    struct IssueParams {
        Cat cat;
        bytes32 codeHash; // keccak256(normalized letter code)
        bytes32 chipCommit; // keccak256(code, chip) or 0 if no chip
        bytes32 photoHash; // sha256/keccak of the photo file or 0
    }

    struct Certificate {
        Cat cat;
        Status status;
        uint64 issuedAt;
        uint64 revokedAt;
        bytes32 photoHash;
        uint32 photoVersion;
        bool hasChip;
    }

    // ───────────────────────── Errors ─────────────────────────

    error NotAdmin();
    error ZeroAddress();
    error EmptyAdmins();
    error AlreadyAdmin();
    error NotAnAdmin();
    error LastAdmin();
    error EmptyCode();
    error CodeAlreadyUsed();
    error InvalidText();
    error InvalidDate();
    error NotValid();
    error NotRevoked();
    error TransferRestricted();

    // ───────────────────────── Events ─────────────────────────

    event Issued(uint256 indexed tokenId, bytes32 indexed codeHash);
    event PhotoSet(uint256 indexed tokenId, bytes32 photoHash, uint32 version);
    event Revoked(uint256 indexed tokenId, string reason);
    event Burned(uint256 indexed tokenId);
    event AdminAdded(address indexed admin, address indexed by);
    event AdminRemoved(address indexed admin, address indexed by);
    event CustodianChanged(address indexed custodian);
    event ImageBaseChanged(string imageBase);

    // ───────────────────────── Storage ─────────────────────────

    uint256 private constant MAX_SHORT = 64;
    uint256 private constant MAX_REASON = 200;

    mapping(address => bool) public isAdmin;
    uint256 public adminCount;

    address public custodian;
    string public imageBase; // e.g. https://reyesfelinos.com/certificados/fotos/

    uint256 public totalIssued; // also the last token id (ids start at 1)

    mapping(uint256 => Certificate) private _certs;
    mapping(uint256 => bytes32) private _chipCommit;
    mapping(bytes32 => uint256) public tokenOfCodeHash; // never cleared => a code is never reused

    // ───────────────────────── Modifiers ─────────────────────────

    modifier onlyAdmin() {
        _onlyAdmin();
        _;
    }

    function _onlyAdmin() private view {
        if (!isAdmin[msg.sender]) revert NotAdmin();
    }

    // ───────────────────────── Constructor ─────────────────────────

    constructor(address[] memory admins, address custodian_, string memory imageBase_)
        ERC721("Reyes Felinos Certificate", "RFCERT")
    {
        if (admins.length == 0) revert EmptyAdmins();
        if (custodian_ == address(0)) revert ZeroAddress();
        for (uint256 i; i < admins.length; ++i) {
            address a = admins[i];
            if (a == address(0)) revert ZeroAddress();
            if (isAdmin[a]) revert AlreadyAdmin();
            isAdmin[a] = true;
            emit AdminAdded(a, msg.sender);
        }
        adminCount = admins.length;
        custodian = custodian_;
        imageBase = imageBase_;
    }

    // ───────────────────────── Admin management ─────────────────────────

    function addAdmin(address a) external onlyAdmin {
        if (a == address(0)) revert ZeroAddress();
        if (isAdmin[a]) revert AlreadyAdmin();
        isAdmin[a] = true;
        ++adminCount;
        emit AdminAdded(a, msg.sender);
    }

    function removeAdmin(address a) external onlyAdmin {
        if (!isAdmin[a]) revert NotAnAdmin();
        if (adminCount == 1) revert LastAdmin(); // never leave the contract orphaned
        isAdmin[a] = false;
        --adminCount;
        emit AdminRemoved(a, msg.sender);
    }

    function setCustodian(address c) external onlyAdmin {
        if (c == address(0)) revert ZeroAddress();
        custodian = c;
        emit CustodianChanged(c);
    }

    function setImageBase(string calldata base) external onlyAdmin {
        imageBase = base;
        emit ImageBaseChanged(base);
    }

    // ───────────────────────── Issue / photo / revoke / burn ─────────────────────────

    /// @notice Mints a new certificate to the custodian.
    function issue(IssueParams calldata p) external onlyAdmin returns (uint256 tokenId) {
        if (p.codeHash == bytes32(0)) revert EmptyCode();
        if (tokenOfCodeHash[p.codeHash] != 0) revert CodeAlreadyUsed();
        _validateCat(p.cat);

        tokenId = ++totalIssued;
        tokenOfCodeHash[p.codeHash] = tokenId;

        Certificate storage c = _certs[tokenId];
        c.cat = p.cat;
        c.status = Status.Valid;
        c.issuedAt = uint64(block.timestamp);
        _chipCommit[tokenId] = p.chipCommit;
        c.hasChip = p.chipCommit != bytes32(0);

        _mint(custodian, tokenId);
        emit Issued(tokenId, p.codeHash);

        if (p.photoHash != bytes32(0)) _setPhoto(tokenId, p.photoHash);
    }

    /// @notice Replaces the photo reference. Every change is kept in the event log.
    function setPhoto(uint256 tokenId, bytes32 photoHash) external onlyAdmin {
        if (_certs[tokenId].status != Status.Valid) revert NotValid();
        _setPhoto(tokenId, photoHash);
    }

    /// @notice Marks a certificate as invalid. The record stays on-chain.
    function revoke(uint256 tokenId, string calldata reason) external onlyAdmin {
        Certificate storage c = _certs[tokenId];
        if (c.status != Status.Valid) revert NotValid();
        if (bytes(reason).length > MAX_REASON || !_cleanText(bytes(reason))) revert InvalidText();
        c.status = Status.Revoked;
        c.revokedAt = uint64(block.timestamp);
        emit Revoked(tokenId, reason);
    }

    /// @notice Destroys a token. Only possible after revoke(). The code hash stays
    ///         reserved forever so a code can never be reissued.
    function burn(uint256 tokenId) external onlyAdmin {
        Certificate storage c = _certs[tokenId];
        if (c.status != Status.Revoked) revert NotRevoked();
        c.status = Status.Burned;
        delete c.cat;
        c.photoHash = bytes32(0);
        _burn(tokenId);
        emit Burned(tokenId);
    }

    // ───────────────────────── Views (free for the front end) ─────────────────────────

    /// @notice Looks a letter up by the hash of its code. tokenId == 0 means not found.
    function verify(bytes32 codeHash) external view returns (uint256 tokenId, Certificate memory cert) {
        tokenId = tokenOfCodeHash[codeHash];
        if (tokenId != 0) cert = _certs[tokenId];
    }

    function getCertificate(uint256 tokenId) external view returns (Certificate memory) {
        return _certs[tokenId];
    }

    /// @notice True if the commit equals keccak256(code, chip) stored at issuance.
    function checkChip(uint256 tokenId, bytes32 commit) external view returns (bool) {
        bytes32 stored = _chipCommit[tokenId];
        return stored != bytes32(0) && stored == commit;
    }

    function tokenURI(uint256 tokenId) public view override returns (string memory) {
        _requireOwned(tokenId);
        Certificate storage c = _certs[tokenId];
        string memory image = c.photoHash == bytes32(0)
            ? ""
            : string.concat(imageBase, uint256(c.photoHash).toHexString(32), ".webp");
        bytes memory json = abi.encodePacked(
            '{"name":"Reyes Felinos #', tokenId.toString(), " - ", c.cat.name,
            '","description":"Certificate of authenticity","image":"', image,
            '","attributes":[',
            _attr("Breed", c.cat.breed), ",",
            _attr("Sex", c.cat.sex), ",",
            _attr("Color", c.cat.color), ",",
            _attr("Registry", c.cat.registry), ",",
            _attr("Status", c.status == Status.Valid ? "Valid" : "Revoked"),
            "]}"
        );
        return string.concat("data:application/json;base64,", Base64.encode(json));
    }

    // ───────────────────────── Transfer lock ─────────────────────────

    /// @dev Mint and burn pass (they are admin-gated already). Any other move
    ///      needs an admin as msg.sender, so holders cannot sell the certificate.
    function _update(address to, uint256 tokenId, address auth) internal override returns (address) {
        address from = _ownerOf(tokenId);
        if (from != address(0) && to != address(0) && !isAdmin[msg.sender]) revert TransferRestricted();
        return super._update(to, tokenId, auth);
    }

    // ───────────────────────── Internals ─────────────────────────

    function _setPhoto(uint256 tokenId, bytes32 photoHash) private {
        Certificate storage c = _certs[tokenId];
        c.photoHash = photoHash;
        emit PhotoSet(tokenId, photoHash, ++c.photoVersion);
    }

    function _validateCat(Cat calldata k) private view {
        if (
            !_okShort(k.name, true) || !_okShort(k.breed, true) || !_okShort(k.sex, true) || !_okShort(k.color, false)
                || !_okShort(k.registry, false) || !_okShort(k.sire, false) || !_okShort(k.dam, false)
        ) revert InvalidText();
        if (k.birthDate == 0 || k.birthDate > block.timestamp) revert InvalidDate();
    }

    function _okShort(string calldata s, bool required) private pure returns (bool) {
        bytes calldata b = bytes(s);
        if (required && b.length == 0) return false;
        return b.length <= MAX_SHORT && _cleanText(b);
    }

    /// @dev Rejects control chars, quotes and backslash so the on-chain JSON stays valid.
    function _cleanText(bytes memory b) private pure returns (bool) {
        for (uint256 i; i < b.length; ++i) {
            bytes1 ch = b[i];
            if (ch < 0x20 || ch == 0x22 || ch == 0x5C || ch == 0x7F) return false;
        }
        return true;
    }

    function _attr(string memory k, string memory v) private pure returns (string memory) {
        return string.concat('{"trait_type":"', k, '","value":"', v, '"}');
    }
}
