-- FivePD 2.0 Enhanced.10 reference schema from migration 20251228.
-- Extracted from a clean MariaDB database. No accounts or data are included.
-- To inspect a live database, use MARIADB-CHECK.sql.

CREATE TABLE `__fivepd_migrations` (
  `Id` varchar(100) NOT NULL,
  `Description` varchar(255) NOT NULL,
  `AppliedAt` datetime NOT NULL,
  PRIMARY KEY (`Id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_general_ci;

CREATE TABLE `fivepd_user_callsigns` (
  `Id` int(11) NOT NULL AUTO_INCREMENT,
  `FormatValues` text DEFAULT NULL,
  PRIMARY KEY (`Id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_general_ci;

CREATE TABLE `fivepd_departments` (
  `Id` int(11) NOT NULL AUTO_INCREMENT,
  `Name` varchar(255) NOT NULL,
  `Callsign` varchar(50) NOT NULL,
  `UseGlobalRanks` tinyint(4) NOT NULL DEFAULT 1,
  `CallsignFormat` text DEFAULT NULL,
  `MaxUsers` int(11) NOT NULL DEFAULT 0,
  `DefaultRankId` int(11) DEFAULT NULL,
  PRIMARY KEY (`Id`),
  KEY `idx_departments_name` (`Name`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_general_ci;

CREATE TABLE `fivepd_ranks` (
  `Id` int(11) NOT NULL AUTO_INCREMENT,
  `Global` tinyint(4) NOT NULL DEFAULT 0,
  `RequiredXp` int(11) NOT NULL DEFAULT 0,
  `Name` varchar(255) NOT NULL,
  `Permission` text DEFAULT NULL,
  PRIMARY KEY (`Id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_general_ci;

CREATE TABLE `fivepd_divisions` (
  `Id` int(11) NOT NULL AUTO_INCREMENT,
  `Name` varchar(255) NOT NULL,
  `DepartmentId` int(11) DEFAULT NULL,
  PRIMARY KEY (`Id`),
  KEY `idx_divisions_dept` (`DepartmentId`),
  CONSTRAINT `fivepd_divisions_ibfk_1` FOREIGN KEY (`DepartmentId`) REFERENCES `fivepd_departments` (`Id`) ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_general_ci;

CREATE TABLE `fivepd_department_rank` (
  `DepartmentId` int(11) NOT NULL,
  `RankId` int(11) NOT NULL,
  PRIMARY KEY (`DepartmentId`,`RankId`),
  KEY `RankId` (`RankId`),
  CONSTRAINT `fivepd_department_rank_ibfk_1` FOREIGN KEY (`DepartmentId`) REFERENCES `fivepd_departments` (`Id`) ON DELETE CASCADE,
  CONSTRAINT `fivepd_department_rank_ibfk_2` FOREIGN KEY (`RankId`) REFERENCES `fivepd_ranks` (`Id`) ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_general_ci;

CREATE TABLE `fivepd_department_area_coordinates` (
  `Id` int(11) NOT NULL AUTO_INCREMENT,
  `DepartmentId` int(11) DEFAULT NULL,
  `X` float NOT NULL,
  `Y` float NOT NULL,
  PRIMARY KEY (`Id`),
  KEY `idx_dept_area_coords_dept` (`DepartmentId`),
  CONSTRAINT `fivepd_department_area_coordinates_ibfk_1` FOREIGN KEY (`DepartmentId`) REFERENCES `fivepd_departments` (`Id`) ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_general_ci;

CREATE TABLE `fivepd_incident_histories` (
  `Id` varchar(255) NOT NULL,
  `IncidentId` varchar(255) NOT NULL,
  `Title` varchar(255) NOT NULL,
  `Description` text DEFAULT NULL,
  `Location` varchar(255) DEFAULT NULL,
  `Priority` int(11) NOT NULL,
  `Type` int(11) NOT NULL,
  `GeneratedAt` datetime NOT NULL,
  PRIMARY KEY (`Id`),
  KEY `idx_incident_histories_incident_id` (`IncidentId`),
  KEY `idx_incident_histories_generated_at` (`GeneratedAt`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_general_ci;

CREATE TABLE `fivepd_users` (
  `Id` int(11) NOT NULL AUTO_INCREMENT,
  `AccessFivePD` tinyint(4) NOT NULL DEFAULT 1,
  `PreferredLanguage` varchar(10) DEFAULT NULL,
  `FirstLogin` tinyint(4) NOT NULL DEFAULT 1,
  `DismissedWelcomeMessage` tinyint(4) NOT NULL DEFAULT 0,
  `Name` varchar(255) DEFAULT NULL,
  `IdentifierLicense` varchar(255) DEFAULT NULL,
  `IdentifierDiscord` varchar(255) DEFAULT NULL,
  `IdentifierSteam` varchar(255) DEFAULT NULL,
  `IdentifierXbl` varchar(255) DEFAULT NULL,
  `IdentifierLive` varchar(255) DEFAULT NULL,
  `Xp` int(11) NOT NULL DEFAULT 0,
  `AudioVolume` double NOT NULL DEFAULT 0.5,
  `Role` int(11) NOT NULL DEFAULT 0,
  `Callsign` varchar(50) DEFAULT NULL,
  `UserCallsignFormatId` int(11) DEFAULT NULL,
  `DepartmentId` int(11) DEFAULT NULL,
  `DivisionId` int(11) DEFAULT NULL,
  `RankId` int(11) DEFAULT NULL,
  `FixedRank` tinyint(4) NOT NULL DEFAULT 0,
  PRIMARY KEY (`Id`),
  KEY `UserCallsignFormatId` (`UserCallsignFormatId`),
  KEY `idx_users_license` (`IdentifierLicense`),
  KEY `idx_users_discord` (`IdentifierDiscord`),
  KEY `idx_users_steam` (`IdentifierSteam`),
  KEY `idx_users_dept` (`DepartmentId`),
  KEY `idx_users_division` (`DivisionId`),
  KEY `idx_users_rank` (`RankId`),
  CONSTRAINT `fivepd_users_ibfk_1` FOREIGN KEY (`UserCallsignFormatId`) REFERENCES `fivepd_user_callsigns` (`Id`) ON DELETE SET NULL,
  CONSTRAINT `fivepd_users_ibfk_2` FOREIGN KEY (`DepartmentId`) REFERENCES `fivepd_departments` (`Id`) ON DELETE SET NULL,
  CONSTRAINT `fivepd_users_ibfk_3` FOREIGN KEY (`DivisionId`) REFERENCES `fivepd_divisions` (`Id`) ON DELETE SET NULL,
  CONSTRAINT `fivepd_users_ibfk_4` FOREIGN KEY (`RankId`) REFERENCES `fivepd_ranks` (`Id`) ON DELETE SET NULL
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_general_ci;

CREATE TABLE `fivepd_messages` (
  `Id` int(11) NOT NULL AUTO_INCREMENT,
  `Sender` varchar(255) NOT NULL,
  `Subject` varchar(255) NOT NULL,
  `Content` text NOT NULL,
  `SentAt` datetime NOT NULL,
  `HasRead` tinyint(4) NOT NULL DEFAULT 0,
  `UserId` int(11) DEFAULT NULL,
  PRIMARY KEY (`Id`),
  KEY `idx_messages_user` (`UserId`),
  CONSTRAINT `fivepd_messages_ibfk_1` FOREIGN KEY (`UserId`) REFERENCES `fivepd_users` (`Id`) ON DELETE SET NULL
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_general_ci;

CREATE TABLE `fivepd_incident_history_users` (
  `Id` int(11) NOT NULL AUTO_INCREMENT,
  `UserId` int(11) NOT NULL,
  `IncidentHistoryId` varchar(255) NOT NULL,
  PRIMARY KEY (`Id`),
  KEY `idx_incident_history_users_user` (`UserId`),
  KEY `idx_incident_history_users_incident` (`IncidentHistoryId`),
  CONSTRAINT `fivepd_incident_history_users_ibfk_1` FOREIGN KEY (`UserId`) REFERENCES `fivepd_users` (`Id`) ON DELETE CASCADE,
  CONSTRAINT `fivepd_incident_history_users_ibfk_2` FOREIGN KEY (`IncidentHistoryId`) REFERENCES `fivepd_incident_histories` (`Id`) ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_general_ci;

CREATE TABLE `fivepd_ped_data` (
  `Id` int(11) NOT NULL AUTO_INCREMENT,
  `Gender` int(11) NOT NULL,
  `Firstname` varchar(255) NOT NULL,
  `Lastname` varchar(255) NOT NULL,
  `Birthdate` datetime NOT NULL,
  `Items` text DEFAULT NULL,
  `Warrants` text DEFAULT NULL,
  `AlcoholLevel` double NOT NULL,
  `Drugs` text DEFAULT NULL,
  PRIMARY KEY (`Id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_general_ci;

CREATE TABLE `fivepd_ped_licenses` (
  `Id` varchar(255) NOT NULL,
  `PedDataId` int(11) NOT NULL,
  `Type` int(11) NOT NULL,
  `Status` int(11) NOT NULL,
  `IssueDate` datetime NOT NULL,
  `ExpirationDate` datetime NOT NULL,
  PRIMARY KEY (`Id`),
  KEY `idx_ped_licenses_ped` (`PedDataId`),
  CONSTRAINT `fivepd_ped_licenses_ibfk_1` FOREIGN KEY (`PedDataId`) REFERENCES `fivepd_ped_data` (`Id`) ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_general_ci;

CREATE TABLE `fivepd_vehicle_data` (
  `Id` int(11) NOT NULL AUTO_INCREMENT,
  `PedDataId` int(11) DEFAULT NULL,
  `LicensePlate` varchar(50) NOT NULL,
  `Color` varchar(50) DEFAULT NULL,
  `Brand` varchar(255) DEFAULT NULL,
  `Items` text DEFAULT NULL,
  PRIMARY KEY (`Id`),
  KEY `idx_vehicle_data_ped` (`PedDataId`),
  CONSTRAINT `fivepd_vehicle_data_ibfk_1` FOREIGN KEY (`PedDataId`) REFERENCES `fivepd_ped_data` (`Id`) ON DELETE SET NULL
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_general_ci;

CREATE TABLE `fivepd_vehicle_documents` (
  `Id` varchar(255) NOT NULL,
  `VehicleDataId` int(11) NOT NULL,
  `Type` int(11) NOT NULL,
  `Status` int(11) NOT NULL,
  `IssueDate` datetime NOT NULL,
  `ExpirationDate` datetime NOT NULL,
  PRIMARY KEY (`Id`),
  KEY `idx_vehicle_documents_vehicle` (`VehicleDataId`),
  CONSTRAINT `fivepd_vehicle_documents_ibfk_1` FOREIGN KEY (`VehicleDataId`) REFERENCES `fivepd_vehicle_data` (`Id`) ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_general_ci;

CREATE TABLE `fivepd_vehicle_configs` (
  `Id` int(11) NOT NULL AUTO_INCREMENT,
  `Type` int(11) NOT NULL,
  `Name` varchar(255) NOT NULL,
  `Model` varchar(255) NOT NULL,
  `Livery` int(11) NOT NULL DEFAULT 0,
  `Extras` text DEFAULT NULL,
  `Options` text DEFAULT NULL,
  PRIMARY KEY (`Id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_general_ci;

CREATE TABLE `fivepd_callout_details` (
  `Id` int(11) NOT NULL AUTO_INCREMENT,
  `Active` tinyint(4) NOT NULL DEFAULT 0,
  `TypeName` varchar(255) NOT NULL,
  `AssemblyName` varchar(255) NOT NULL,
  `RulesetType` int(11) NOT NULL,
  PRIMARY KEY (`Id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_general_ci;

CREATE TABLE `fivepd_callout_details_departments` (
  `CalloutDetailsId` int(11) NOT NULL,
  `DepartmentId` int(11) NOT NULL,
  PRIMARY KEY (`CalloutDetailsId`,`DepartmentId`),
  KEY `DepartmentId` (`DepartmentId`),
  CONSTRAINT `fivepd_callout_details_departments_ibfk_1` FOREIGN KEY (`CalloutDetailsId`) REFERENCES `fivepd_callout_details` (`Id`) ON DELETE CASCADE,
  CONSTRAINT `fivepd_callout_details_departments_ibfk_2` FOREIGN KEY (`DepartmentId`) REFERENCES `fivepd_departments` (`Id`) ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_general_ci;

CREATE TABLE `fivepd_variable_data_sets` (
  `Id` varchar(255) NOT NULL,
  PRIMARY KEY (`Id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_general_ci;

CREATE TABLE `fivepd_variable_data_entities` (
  `Id` varchar(255) NOT NULL,
  `SetId` varchar(255) NOT NULL,
  PRIMARY KEY (`Id`),
  KEY `idx_variable_data_entities_set` (`SetId`),
  CONSTRAINT `fivepd_variable_data_entities_ibfk_1` FOREIGN KEY (`SetId`) REFERENCES `fivepd_variable_data_sets` (`Id`) ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_general_ci;

CREATE TABLE `fivepd_variable_data_attributes` (
  `Id` int(11) NOT NULL AUTO_INCREMENT,
  `SetId` varchar(255) NOT NULL,
  `DataType` int(11) NOT NULL,
  `AddonId` varchar(255) NOT NULL,
  `Name` varchar(255) NOT NULL,
  `DisplayOrder` int(11) NOT NULL,
  `Required` tinyint(4) NOT NULL DEFAULT 0,
  `Hidden` tinyint(4) NOT NULL DEFAULT 0,
  `Readonly` tinyint(4) NOT NULL DEFAULT 0,
  `ShowInGrid` tinyint(4) NOT NULL DEFAULT 0,
  `Placeholder` varchar(255) DEFAULT NULL,
  `Label` varchar(255) DEFAULT NULL,
  `HelpLabel` varchar(255) DEFAULT NULL,
  `Options` text DEFAULT NULL,
  PRIMARY KEY (`Id`),
  KEY `idx_variable_data_attributes_set` (`SetId`),
  CONSTRAINT `fivepd_variable_data_attributes_ibfk_1` FOREIGN KEY (`SetId`) REFERENCES `fivepd_variable_data_sets` (`Id`) ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_general_ci;

CREATE TABLE `fivepd_variable_data_values` (
  `Id` int(11) NOT NULL AUTO_INCREMENT,
  `AttributeId` int(11) NOT NULL,
  `EntityId` varchar(255) NOT NULL,
  `Value` text DEFAULT NULL,
  PRIMARY KEY (`Id`),
  KEY `idx_variable_data_values_attribute` (`AttributeId`),
  KEY `idx_variable_data_values_entity` (`EntityId`),
  CONSTRAINT `fivepd_variable_data_values_ibfk_1` FOREIGN KEY (`AttributeId`) REFERENCES `fivepd_variable_data_attributes` (`Id`) ON DELETE CASCADE,
  CONSTRAINT `fivepd_variable_data_values_ibfk_2` FOREIGN KEY (`EntityId`) REFERENCES `fivepd_variable_data_entities` (`Id`) ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_general_ci;

CREATE TABLE `fivepd_locations` (
  `Id` int(11) NOT NULL AUTO_INCREMENT,
  `Name` varchar(255) NOT NULL,
  `Type` int(11) NOT NULL,
  `Position` text NOT NULL,
  PRIMARY KEY (`Id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_general_ci;

CREATE TABLE `fivepd_assistance_service_type_configs` (
  `Id` int(11) NOT NULL AUTO_INCREMENT,
  `TypeName` varchar(255) NOT NULL,
  `AssemblyName` varchar(255) NOT NULL,
  `Active` tinyint(4) NOT NULL DEFAULT 0,
  `Enabled` tinyint(4) NOT NULL DEFAULT 0,
  `SpawnType` varchar(50) NOT NULL DEFAULT 'AUTO',
  `ManualSpawnLocations` text DEFAULT NULL,
  PRIMARY KEY (`Id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_general_ci;

CREATE TABLE `fivepd_assistance_service_stations` (
  `Id` int(11) NOT NULL AUTO_INCREMENT,
  `Name` varchar(255) NOT NULL,
  `Position` text NOT NULL,
  PRIMARY KEY (`Id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_general_ci;

CREATE TABLE `fivepd_assistance_service_station_type_configs` (
  `Id` int(11) NOT NULL AUTO_INCREMENT,
  `AssistanceServiceStationId` int(11) NOT NULL,
  `TypeConfigId` int(11) NOT NULL,
  `Capacity` int(11) NOT NULL,
  `ActiveCapacity` int(11) NOT NULL,
  PRIMARY KEY (`Id`),
  KEY `idx_assistance_station_type_configs_type` (`TypeConfigId`),
  KEY `idx_assistance_station` (`AssistanceServiceStationId`),
  CONSTRAINT `fivepd_assistance_service_station_type_configs_ibfk_1` FOREIGN KEY (`TypeConfigId`) REFERENCES `fivepd_assistance_service_type_configs` (`Id`) ON DELETE CASCADE,
  CONSTRAINT `fivepd_assistance_service_station_type_configs_ibfk_2` FOREIGN KEY (`AssistanceServiceStationId`) REFERENCES `fivepd_assistance_service_stations` (`Id`) ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_general_ci;

CREATE TABLE `fivepd_weapons` (
  `Id` int(11) NOT NULL AUTO_INCREMENT,
  `Name` varchar(255) NOT NULL,
  `Model` varchar(255) NOT NULL,
  PRIMARY KEY (`Id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_general_ci;

CREATE TABLE `fivepd_weapon_components` (
  `Id` int(11) NOT NULL AUTO_INCREMENT,
  `Name` varchar(255) NOT NULL,
  `HashKey` varchar(255) NOT NULL,
  PRIMARY KEY (`Id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_general_ci;

CREATE TABLE `fivepd_loadout_configs` (
  `Id` int(11) NOT NULL AUTO_INCREMENT,
  `Name` varchar(255) NOT NULL,
  PRIMARY KEY (`Id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_general_ci;

CREATE TABLE `fivepd_loadout_weapon` (
  `LoadoutConfigId` int(11) NOT NULL,
  `WeaponId` int(11) NOT NULL,
  PRIMARY KEY (`LoadoutConfigId`,`WeaponId`),
  KEY `WeaponId` (`WeaponId`),
  CONSTRAINT `fivepd_loadout_weapon_ibfk_1` FOREIGN KEY (`LoadoutConfigId`) REFERENCES `fivepd_loadout_configs` (`Id`) ON DELETE CASCADE,
  CONSTRAINT `fivepd_loadout_weapon_ibfk_2` FOREIGN KEY (`WeaponId`) REFERENCES `fivepd_weapons` (`Id`) ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_general_ci;

CREATE TABLE `fivepd_weapon_weaponComponent` (
  `WeaponId` int(11) NOT NULL,
  `WeaponComponentId` int(11) NOT NULL,
  PRIMARY KEY (`WeaponId`,`WeaponComponentId`),
  KEY `WeaponComponentId` (`WeaponComponentId`),
  CONSTRAINT `fivepd_weapon_weaponComponent_ibfk_1` FOREIGN KEY (`WeaponId`) REFERENCES `fivepd_weapons` (`Id`) ON DELETE CASCADE,
  CONSTRAINT `fivepd_weapon_weaponComponent_ibfk_2` FOREIGN KEY (`WeaponComponentId`) REFERENCES `fivepd_weapon_components` (`Id`) ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_general_ci;
