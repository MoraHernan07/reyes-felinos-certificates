// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Script, console} from "forge-std/Script.sol";
import {ReyesFelinosCertificate} from "../src/ReyesFelinosCertificate.sol";

/// @notice Deploys the certificate contract.
/// Env vars:
///   ADMINS      comma-separated admin wallets (2 or 3)
///   CUSTODIAN   wallet that holds every certificate
///   IMAGE_BASE  public folder for photos, ends with "/"
/// Run (testnet first):
///   forge script script/Deploy.s.sol --rpc-url arbitrum_sepolia --account deployer --broadcast --verify
contract Deploy is Script {
    function run() external returns (ReyesFelinosCertificate rf) {
        address[] memory admins = vm.envAddress("ADMINS", ",");
        address custodian = vm.envAddress("CUSTODIAN");
        string memory imageBase = vm.envString("IMAGE_BASE");

        vm.startBroadcast();
        rf = new ReyesFelinosCertificate(admins, custodian, imageBase);
        vm.stopBroadcast();

        console.log("ReyesFelinosCertificate:", address(rf));
    }
}
