-- Run against the database selected by FivePD, for example mysql -D fivepd.
-- This file reads database metadata and table counts.

SELECT DATABASE() AS selected_database, CURRENT_USER() AS matched_account,
       VERSION() AS server_version;

SELECT DEFAULT_CHARACTER_SET_NAME AS database_charset,
       DEFAULT_COLLATION_NAME AS database_collation
FROM information_schema.SCHEMATA
WHERE SCHEMA_NAME = DATABASE();

SELECT Id AS migration_id, Description, AppliedAt
FROM __fivepd_migrations
ORDER BY Id;

-- An empty result means all 31 tables from the initial FivePD 2.0 schema exist.
SELECT expected.table_name AS missing_table
FROM (
    SELECT '__fivepd_migrations' AS table_name
    UNION ALL SELECT 'fivepd_assistance_service_station_type_configs'
    UNION ALL SELECT 'fivepd_assistance_service_stations'
    UNION ALL SELECT 'fivepd_assistance_service_type_configs'
    UNION ALL SELECT 'fivepd_callout_details'
    UNION ALL SELECT 'fivepd_callout_details_departments'
    UNION ALL SELECT 'fivepd_department_area_coordinates'
    UNION ALL SELECT 'fivepd_department_rank'
    UNION ALL SELECT 'fivepd_departments'
    UNION ALL SELECT 'fivepd_divisions'
    UNION ALL SELECT 'fivepd_incident_histories'
    UNION ALL SELECT 'fivepd_incident_history_users'
    UNION ALL SELECT 'fivepd_loadout_configs'
    UNION ALL SELECT 'fivepd_loadout_weapon'
    UNION ALL SELECT 'fivepd_locations'
    UNION ALL SELECT 'fivepd_messages'
    UNION ALL SELECT 'fivepd_ped_data'
    UNION ALL SELECT 'fivepd_ped_licenses'
    UNION ALL SELECT 'fivepd_ranks'
    UNION ALL SELECT 'fivepd_user_callsigns'
    UNION ALL SELECT 'fivepd_users'
    UNION ALL SELECT 'fivepd_variable_data_attributes'
    UNION ALL SELECT 'fivepd_variable_data_entities'
    UNION ALL SELECT 'fivepd_variable_data_sets'
    UNION ALL SELECT 'fivepd_variable_data_values'
    UNION ALL SELECT 'fivepd_vehicle_configs'
    UNION ALL SELECT 'fivepd_vehicle_data'
    UNION ALL SELECT 'fivepd_vehicle_documents'
    UNION ALL SELECT 'fivepd_weapon_components'
    UNION ALL SELECT 'fivepd_weapon_weaponComponent'
    UNION ALL SELECT 'fivepd_weapons'
) AS expected
LEFT JOIN information_schema.TABLES AS installed
       ON installed.TABLE_SCHEMA = DATABASE()
      AND (BINARY installed.TABLE_NAME = BINARY expected.table_name
           OR (@@lower_case_table_names <> 0 AND LOWER(installed.TABLE_NAME) = LOWER(expected.table_name)))
      AND installed.TABLE_TYPE = 'BASE TABLE'
WHERE installed.TABLE_NAME IS NULL
ORDER BY expected.table_name;

-- Expect the composite primary key (CalloutDetailsId, DepartmentId) and
-- foreign keys to fivepd_callout_details.Id and fivepd_departments.Id.
SHOW CREATE TABLE fivepd_callout_details_departments;

-- Histories use a non-empty application-assigned varchar key, not AUTO_INCREMENT.
SHOW CREATE TABLE fivepd_incident_histories;
SELECT COUNT(*) AS legacy_empty_history_ids FROM fivepd_incident_histories WHERE Id = '';

-- Enhanced.18: expect seven registered legacy patrol callouts after startup.
SELECT TypeName, Active
FROM fivepd_callout_details
WHERE AssemblyName IN ('FivePD.IA.LegacyPatrol', 'FivePD.IA.AmbientEvents')
ORDER BY AssemblyName, TypeName;

SELECT 'departments' AS data_group, COUNT(*) AS row_count FROM fivepd_departments
UNION ALL SELECT 'ranks', COUNT(*) FROM fivepd_ranks
UNION ALL SELECT 'callout types', COUNT(*) FROM fivepd_callout_details
UNION ALL SELECT 'users', COUNT(*) FROM fivepd_users;

-- Classic archive is created lazily, after the first successful F3 session.
-- No row here before first use does not mean the core schema is broken.
SELECT TABLE_NAME, ENGINE
FROM information_schema.TABLES
WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'fivepd_classic_records';
