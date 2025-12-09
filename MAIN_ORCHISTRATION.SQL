
DO
BEGIN
DECLARE lv_target_schema_name_m NVARCHAR(256); -- Suffix _m for master scope
DECLARE lv_target_table_name_m NVARCHAR(256);
DECLARE lv_source_virtual_schema_name_m NVARCHAR(256);
DECLARE lv_source_virtual_table_name_m NVARCHAR(256);
DECLARE lv_primary_key_columns_m NVARCHAR(4000);
DECLARE lv_exclude_columns_m NVARCHAR(5000);
DECLARE lv_target_system_alias_m NVARCHAR(100);
DECLARE lv_source_system_alias_m NVARCHAR(100);
DECLARE lv_control_id_m INTEGER;

DECLARE lv_comparison_run_id_m VARCHAR(100);
DECLARE lv_master_run_prefix VARCHAR(30) := 'BATCH_' || TO_VARCHAR(NOW(), 'YYYYMMDDHH24MISS');

DECLARE lv_proc_status_out NVARCHAR(100);
DECLARE lv_proc_error_message_out NCLOB;
DECLARE lv_overall_errors INTEGER := 0;

DECLARE LV_DATA_SCOPE_FILTER_RULESET_ID_M NVARCHAR(100);
DECLARE LV_VALUE_MAPPING_RULESET_ID_M NVARCHAR(100);
DECLARE LV_TRANSFORMATION_RULESET_ID_M NVARCHAR(100);
DECLARE LV_COMPARISON_MODE_M NVARCHAR(100);
DECLARE lv_comparison_results_schema VARCHAR(255);
DECLARE lv_comparison_results_table VARCHAR(255);


-- Cursor to iterate through the control table
DECLARE CURSOR c_tables_to_compare FOR
SELECT
"CONTROL_ID", "TARGET_SCHEMA_NAME", "TARGET_TABLE_NAME",
"SOURCE_VIRTUAL_SCHEMA_NAME", "SOURCE_VIRTUAL_TABLE_NAME","TARGET_SCHEMA", "TARGET_TABLE",
"PRIMARY_KEY_COLUMNS", COALESCE("EXCLUDE_COLUMNS", '') AS "EXCLUDE_COLUMNS",
"TARGET_SYSTEM_ALIAS", "SOURCE_SYSTEM_ALIAS", "DATA_SCOPE_FILTER_RULESET_ID","VALUE_MAPPING_RULESET_ID","TRANSFORMATION_RULESET_ID","COMPARISON_MODE"
FROM "COMPARISON_CONTROL_TABLE"
WHERE "IS_ACTIVE" = TRUE
ORDER BY "CONTROL_ID";

FOR cur_row AS c_tables_to_compare DO
lv_control_id_m := cur_row."CONTROL_ID";
lv_target_schema_name_m := cur_row."TARGET_SCHEMA_NAME";
lv_target_table_name_m := cur_row."TARGET_TABLE_NAME";
lv_source_virtual_schema_name_m := cur_row."SOURCE_VIRTUAL_SCHEMA_NAME";
lv_source_virtual_table_name_m := cur_row."SOURCE_VIRTUAL_TABLE_NAME";
lv_comparison_results_schema := cur_row."TARGET_SCHEMA";
lv_comparison_results_table := cur_row."TARGET_TABLE";
lv_primary_key_columns_m := cur_row."PRIMARY_KEY_COLUMNS";
lv_exclude_columns_m := cur_row."EXCLUDE_COLUMNS";
lv_target_system_alias_m := cur_row."TARGET_SYSTEM_ALIAS";
lv_source_system_alias_m := cur_row."SOURCE_SYSTEM_ALIAS";
lv_data_scope_filter_ruleset_id_m := cur_row."DATA_SCOPE_FILTER_RULESET_ID";
lv_value_mapping_ruleset_id_m := cur_row."VALUE_MAPPING_RULESET_ID";
lv_transformation_ruleset_id_m := cur_row."TRANSFORMATION_RULESET_ID";
lv_comparison_mode_m := cur_row."COMPARISON_MODE";



-- Generate a unique run ID for this specific table comparison
lv_comparison_run_id_m := :lv_master_run_prefix || '_' || UPPER(SUBSTRING(REPLACE(:lv_target_table_name_m, '_', ''), 1, 20)) || '_' || LPAD(:lv_control_id_m, 5, '0');

lv_proc_status_out := NULL;
lv_proc_error_message_out := NULL;

BEGIN
DECLARE EXIT HANDLER FOR SQLEXCEPTION
BEGIN
lv_proc_status_out := 'ERROR_CALLING_PROC';
lv_proc_error_message_out := 'Failed to CALL COMPARE_TABLES ' || :lv_target_table_name_m ||
'. SQLCODE: ' || ::SQL_ERROR_CODE || ' MSG: ' || ::SQL_ERROR_MESSAGE;
END;


--Debug
/*
select :lv_target_schema_name_m, 
:lv_target_table_name_m,
lv_source_virtual_schema_name_m,
:lv_source_virtual_table_name_m,
:lv_comparison_results_schema,
:lv_comparison_results_table from DUMMY;
*/

CALL "COMPARE_TABLES"(
schema_name1 => :lv_target_schema_name_m,
table_name1 => :lv_target_table_name_m,
schema_name2 => :lv_source_virtual_schema_name_m,
table_name2 => :lv_source_virtual_table_name_m,
target_schema => :lv_comparison_results_schema,
target_table => :lv_comparison_results_table,
--iv_primary_key_columns => :lv_primary_key_columns_m,
exclude_columns => :lv_exclude_columns_m--,
--iv_target_system_alias => :lv_target_system_alias_m,
--iv_source_system_alias => :lv_source_system_alias_m,
--iv_comparison_run_id => :lv_comparison_run_id_m,
--ov_status => lv_proc_status_out,
--ov_error_message => lv_proc_error_message_out
--iv_data_scope_filter_ruleset_id => :lv_data_scope_filter_ruleset_id_m,
--iv_value_mapping_ruleset_id => :lv_value_mapping_ruleset_id_m,
--iv_transformation_ruleset_id => :lv_transformation_ruleset_id_m,
--iv_comparison_mode => :lv_comparison_mode_m,
--ov_status => lv_proc_status_out,
--ov_error_message => lv_proc_error_message_out
);
END;

IF :lv_proc_status_out LIKE 'ERROR_%' THEN
lv_overall_errors := :lv_overall_errors + 1;
END IF;

UPDATE "COMPARISON_CONTROL_TABLE"
SET
"LAST_PROCESSED_TIMESTAMP" = CURRENT_UTCTIMESTAMP,
"LAST_RUN_STATUS" = SUBSTRING(COALESCE(:lv_proc_status_out,'UNKNOWN') || ': ' || COALESCE(:lv_proc_error_message_out, ''), 1, 500),
"LAST_COMPARISON_RUN_ID" = :lv_comparison_run_id_m
WHERE "CONTROL_ID" = :lv_control_id_m;

COMMIT; -- Commit after each table processing to save progress
END FOR;

-- Optional: Log a master completion message (e.g., to an audit log or print)
IF :lv_overall_errors > 0 THEN
SELECT :lv_master_run_prefix || ' completed with ' || :lv_overall_errors || ' table(s) encountering errors.' AS "MASTER_RUN_STATUS" FROM DUMMY;
ELSE
SELECT :lv_master_run_prefix || ' completed successfully for all configured active tables.' AS "MASTER_RUN_STATUS" FROM DUMMY;
END IF;

END;
