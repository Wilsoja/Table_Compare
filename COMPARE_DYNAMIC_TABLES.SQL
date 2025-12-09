CREATE OR REPLACE PROCEDURE COMPARE_TABLES (
IN schema_name1 NVARCHAR(256),
IN table_name1 NVARCHAR(256),
IN schema_name2 NVARCHAR(256),
IN table_name2 NVARCHAR(256),
IN target_schema NVARCHAR(256),
IN target_table NVARCHAR(256),
IN exclude_columns NVARCHAR(20000) DEFAULT '' -- Comma-separated list of columns to exclude
)
LANGUAGE SQLSCRIPT
SQL SECURITY INVOKER
AS
BEGIN
-- Declare cursors
DECLARE CURSOR col_cursor FOR
SELECT COLUMN_NAME
FROM SYS.TABLE_COLUMNS
WHERE SCHEMA_NAME = :schema_name1
AND TABLE_NAME = :table_name1
AND COLUMN_NAME NOT IN ('MANDT');

DECLARE CURSOR filter_cursor FOR
SELECT COLUMN_NAME, FILTER_VALUE
FROM FILTER_CONFIG;

-- Other declarations
DECLARE column_list NVARCHAR(20000) := '';
DECLARE key_list NVARCHAR(4000) := '';
DECLARE key_columns NVARCHAR(4000) := '';
DECLARE filter_condition NVARCHAR(4000) := '';
DECLARE sql_statement NVARCHAR(32000);
DECLARE v_count INTEGER;
DECLARE v_column_name NVARCHAR(256);
DECLARE v_input_string NVARCHAR(20000);
DECLARE v_delimiter NVARCHAR(1) := ',';
DECLARE v_pos INTEGER;
DECLARE v_next_pos INTEGER;
DECLARE v_len INTEGER;
DECLARE v_token NVARCHAR(256);
DECLARE v_temp_column NVARCHAR(256);
DECLARE v_valid_columns NVARCHAR(4000) := '';
DECLARE v_table1_column_count INTEGER;

-- Variables for column iteration
DECLARE v_column_list_copy NVARCHAR(4000);
DECLARE v_current_column NVARCHAR(256);
DECLARE v_col_pos INTEGER;
DECLARE v_col_next_pos INTEGER;
DECLARE v_col_len INTEGER;

DECLARE v_dummy INT;
DECLARE v_sql_stmt NVARCHAR(1000);

-- Variables for lookup table handling
DECLARE v_lookup_schema NVARCHAR(256);
DECLARE v_lookup_table NVARCHAR(256);
DECLARE v_source_column NVARCHAR(256);
DECLARE v_target_column NVARCHAR(256);
DECLARE v_lookup_exists BOOLEAN := FALSE;

-- For debugging SQL errors
DECLARE v_error_message NVARCHAR(5000);
DECLARE v_next_row_id INTEGER;

-- Create temporary table for differences
CREATE LOCAL TEMPORARY TABLE #temp_differences (
ROW_ID INTEGER,
TABLE_NAME NVARCHAR(256),
COLUMN_NAME NVARCHAR(256),
PRIMARY_KEYS NVARCHAR(4000),
VALUE1 NVARCHAR(5000),
VALUE2 NVARCHAR(5000)
);

-- Create temporary table to store excluded columns
CREATE LOCAL TEMPORARY TABLE #temp_exclude_columns (
column_name NVARCHAR(256)
);

-- Create temporary table for validating columns
CREATE LOCAL TEMPORARY TABLE #dummy (
dummy_value NVARCHAR(256)
);

-- Parse exclude_columns
IF :exclude_columns IS NOT NULL AND :exclude_columns <> '' THEN
v_input_string := :exclude_columns || ',';
v_pos := 1;
v_len := LENGTH(:v_input_string);

WHILE v_pos <= v_len DO
v_next_pos := LOCATE(:v_input_string, :v_delimiter, v_pos);
IF v_next_pos = 0 THEN
v_next_pos := v_len + 1;
END IF;
v_token := SUBSTR(:v_input_string, v_pos, v_next_pos - v_pos);
IF LENGTH(TRIM(v_token)) > 0 THEN
INSERT INTO #temp_exclude_columns (column_name)
VALUES (LTRIM(RTRIM(REPLACE(REPLACE(v_token, CHAR(13), ''), CHAR(10), ''))));
END IF;
v_pos := v_next_pos + 1;
END WHILE;
END IF;

-- Validate input parameters
IF :schema_name1 IS NULL OR :table_name1 IS NULL OR
:schema_name2 IS NULL OR :table_name2 IS NULL OR
:target_schema IS NULL OR :target_table IS NULL THEN
SIGNAL SQL_ERROR_CODE 10003 SET MESSAGE_TEXT = 'Input parameters cannot be NULL';
END IF;

-- Validate table_name1 has columns
SELECT COUNT(*) INTO v_table1_column_count
FROM SYS.TABLE_COLUMNS
WHERE SCHEMA_NAME = :schema_name1
AND TABLE_NAME = :table_name1
AND COLUMN_NAME NOT IN ('MANDT');
IF :v_table1_column_count = 0 THEN
SIGNAL SQL_ERROR_CODE 10006
SET MESSAGE_TEXT = 'No columns found for table ' || :schema_name1 || '.' || :table_name1;
END IF;

-- Get columns from table1
FOR col AS col_cursor DO
v_temp_column := col.COLUMN_NAME;
IF NOT EXISTS (
SELECT 1
FROM #temp_exclude_columns
WHERE column_name = :v_temp_column
) THEN
BEGIN
DECLARE EXIT HANDLER FOR SQLEXCEPTION
BEGIN
-- Skip column if not in table2
END;

v_sql_stmt := 'INSERT INTO #dummy SELECT COUNT(' || :v_temp_column || ') FROM "' || :schema_name2 || '"."' || :table_name2 || '" WHERE 1 = 0';
EXECUTE IMMEDIATE :v_sql_stmt;

IF :v_valid_columns = '' THEN
v_valid_columns := :v_temp_column;
ELSE
v_valid_columns := :v_valid_columns || ',' || :v_temp_column;
END IF;
END;
END IF;
END FOR;

-- Set column_list
column_list := :v_valid_columns;

-- Check if column_list is empty
IF :column_list IS NULL OR :column_list = '' THEN
SIGNAL SQL_ERROR_CODE 10002
SET MESSAGE_TEXT = 'COLUMN LIST IS EMPTY';
END IF;

-- Get primary key columns
SELECT STRING_AGG('T1.' || COLUMN_NAME || ' = T2.' || COLUMN_NAME, ' AND '),
STRING_AGG('COALESCE(TO_NCHAR(T1.' || COLUMN_NAME || '), ''NULL'')', ' || ''|'' || ')
INTO key_list, key_columns
FROM SYS.CONSTRAINTS
WHERE SCHEMA_NAME = :schema_name1
AND TABLE_NAME = :table_name1
AND IS_PRIMARY_KEY = 'TRUE';

IF :key_list IS NULL OR :key_list = '' THEN
SIGNAL SQL_ERROR_CODE 10004
SET MESSAGE_TEXT = 'No primary key found for table ' || :schema_name1 || '.' || :table_name1;
END IF;

-- Build filter condition
filter_condition := '';
FOR filter_rec AS filter_cursor DO
v_temp_column := filter_rec.COLUMN_NAME;
IF EXISTS (
SELECT 1
FROM SYS.TABLE_COLUMNS TC1
WHERE TC1.SCHEMA_NAME = :schema_name1
AND TC1.TABLE_NAME = :table_name1
AND TC1.COLUMN_NAME = :v_temp_column
AND TC1.COLUMN_NAME NOT IN (
SELECT column_name
FROM #temp_exclude_columns
)
) THEN
BEGIN
DECLARE EXIT HANDLER FOR SQLEXCEPTION
BEGIN
v_temp_column := NULL;
END;
EXECUTE IMMEDIATE 'INSERT INTO #dummy SELECT ' || :v_temp_column || ' FROM "' || :schema_name2 || '"."' || :table_name2 || '" WHERE 1 = 0';
IF :filter_condition = '' THEN
filter_condition := :v_temp_column || ' = ''' || filter_rec.FILTER_VALUE || '''';
ELSE
filter_condition := :filter_condition || ' OR ' || :v_temp_column || ' = ''' || filter_rec.FILTER_VALUE || '''';
END IF;
END;
END IF;
END FOR;

IF :filter_condition IS NULL OR :filter_condition = '' THEN
filter_condition := '';
ELSE
filter_condition := ' WHERE ' || :filter_condition;
END IF;

-- Iterate over columns
IF :column_list IS NOT NULL AND :column_list <> '' THEN
v_column_list_copy := :column_list || ',';
v_col_pos := 1;
v_col_len := LENGTH(:v_column_list_copy);

WHILE v_col_pos <= v_col_len DO
v_col_next_pos := LOCATE(:v_column_list_copy, ',', v_col_pos);
IF v_col_next_pos = 0 THEN
v_col_next_pos := v_col_len + 1;
END IF;
v_current_column := TRIM(SUBSTR(:v_column_list_copy, v_col_pos, v_col_next_pos - v_col_pos));


IF LENGTH(:v_current_column) > 0 THEN
-- Initialize lookup variables
v_lookup_schema := NULL;
v_lookup_table := NULL;
v_source_column := NULL;
v_target_column := NULL;
v_lookup_exists := FALSE;
v_error_message := '';

-- Check for lookup config in permanent table
BEGIN
DECLARE EXIT HANDLER FOR SQLEXCEPTION
BEGIN
--v_error_message := 'Error validating lookup for column ' || :v_current_column || ': ' || ::SQL_ERROR_MESSAGE;
v_lookup_schema := NULL;
v_lookup_exists := FALSE;
END;

-- Get lookup config
SELECT LOOKUP_SCHEMA, LOOKUP_TABLE, SOURCE_COLUMN, TARGET_COLUMN
INTO v_lookup_schema, v_lookup_table, v_source_column, v_target_column
FROM LOOKUP_CONFIGS
WHERE COLUMN_NAME = :v_current_column
AND LOOKUP_SCHEMA IS NOT NULL
AND LOOKUP_TABLE IS NOT NULL
AND SOURCE_COLUMN IS NOT NULL
AND TARGET_COLUMN IS NOT NULL
LIMIT 1;

-- Validate lookup table and columns exist
IF :v_lookup_schema IS NOT NULL THEN
IF EXISTS (
 SELECT 1 FROM SYS.TABLES
WHERE SCHEMA_NAME = :v_lookup_schema
AND TABLE_NAME = :v_lookup_table
) AND EXISTS (
 SELECT 1
FROM SYS.TABLE_COLUMNS
WHERE SCHEMA_NAME = :v_lookup_schema
AND TABLE_NAME = :v_lookup_table
AND COLUMN_NAME = :v_source_column
) AND EXISTS (
 SELECT 1
FROM SYS.TABLE_COLUMNS
WHERE SCHEMA_NAME = :v_lookup_schema
AND TABLE_NAME = :v_lookup_table
AND COLUMN_NAME = :v_target_column
) THEN
-- EXTRA VALIDATION STEP TO MAKE SURE WE CAN ACCESS THE TABLE, FROM WHOMEVER IS CALLING THE STORED PROCEDURE
v_sql_stmt := 'INSERT INTO #dummy SELECT COUNT(*) FROM "' || :v_lookup_schema || '"."' || :v_lookup_table || '" WHERE 1 = 0';
EXECUTE IMMEDIATE :v_sql_stmt;
v_lookup_exists := TRUE;
ELSE
v_error_message := 'Invalid lookup table or columns: ' || :v_lookup_schema || '.' || :v_lookup_table || ' (' || :v_source_column || ', ' || :v_target_column || ')';
v_lookup_schema := NULL;
v_lookup_exists := FALSE;
END IF;
END IF;
END;

-- Calculate next ROW_ID
SELECT COALESCE(MAX(ROW_ID), 0) + 1 INTO v_next_row_id FROM #temp_differences;

-- Log error if lookup validation failed
IF :v_error_message <> '' THEN
INSERT INTO #temp_differences (ROW_ID, TABLE_NAME, COLUMN_NAME, PRIMARY_KEYS, VALUE1, VALUE2)
VALUES (
:v_next_row_id,
:table_name1,
:v_current_column,
'DEBUG',
'Lookup validation failed',
:v_error_message
);
v_next_row_id := :v_next_row_id + 1; -- Increment for next potential insert
END IF;

/*
-- Log if lookup is applied
IF :v_lookup_exists = TRUE THEN
INSERT INTO #temp_differences (ROW_ID, TABLE_NAME, COLUMN_NAME, PRIMARY_KEYS, VALUE1, VALUE2)
VALUES (
:v_next_row_id,
:table_name1,
:v_current_column,
'DEBUG',
'Lookup applied',
'Using ' || :v_lookup_schema || '.' || :v_lookup_table || ' (' || :v_source_column || ' -> ' || :v_target_column || ')'
);
v_next_row_id := :v_next_row_id + 1;
END IF;
*/

IF :v_lookup_schema IS NOT NULL AND :v_lookup_exists = TRUE THEN
-- FIXED: Use distinct alias for mapped column to avoid ambiguity
sql_statement := '
INSERT INTO #temp_differences
SELECT
ROW_NUMBER() OVER () + (SELECT COALESCE(MAX(ROW_ID), 0) FROM #temp_differences) AS ROW_ID,
''' || :table_name1 || ''' AS TABLE_NAME,
' || :key_columns || ' AS PRIMARY_KEYS,
''' || :v_current_column || ''' AS COLUMN_NAME,
COALESCE(TO_NCHAR(T1.' || :v_current_column || '_mapped), ''NULL'') AS VALUE1,
COALESCE(TO_NCHAR(T2.' || :v_current_column || '), ''NULL'') AS VALUE2
FROM (
SELECT T1.*, COALESCE(L.' || :v_target_column || ', T1.' || :v_current_column || ') AS ' || :v_current_column || '_mapped
FROM "' || :schema_name1 || '"."' || :table_name1 || '" T1
LEFT JOIN "' || :v_lookup_schema || '"."' || :v_lookup_table || '" L
ON L.' || :v_source_column || ' = T1.' || :v_current_column || '
' || :filter_condition || '
) T1
FULL OUTER JOIN (
SELECT * FROM "' || :schema_name2 || '"."' || :table_name2 || '" ' || :filter_condition || '
) T2
ON ' || :key_list || '
WHERE
COALESCE(TO_NCHAR(T1.' || :v_current_column || '_mapped), ''NULL'') <> COALESCE(TO_NCHAR(T2.' || :v_current_column || '), ''NULL'')
OR (T1.' || :v_current_column || '_mapped IS NULL AND T2.' || :v_current_column || ' IS NOT NULL)
OR (T1.' || :v_current_column || '_mapped IS NOT NULL AND T2.' || :v_current_column || ' IS NULL)';
ELSE
-- SQL without lookup
sql_statement := '
INSERT INTO #temp_differences
SELECT
ROW_NUMBER() OVER () + (SELECT COALESCE(MAX(ROW_ID), 0) FROM #temp_differences) AS ROW_ID,
''' || :table_name1 || ''' AS TABLE_NAME,
' || :key_columns || ' AS PRIMARY_KEYS,
''' || :v_current_column || ''' AS COLUMN_NAME,
COALESCE(TO_NCHAR(T1.' || :v_current_column || '), ''NULL'') AS VALUE1,
COALESCE(TO_NCHAR(T2.' || :v_current_column || '), ''NULL'') AS VALUE2
FROM (
SELECT * FROM "' || :schema_name1 || '"."' || :table_name1 || '" ' || :filter_condition || '
) T1
FULL OUTER JOIN (
SELECT * FROM "' || :schema_name2 || '"."' || :table_name2 || '" ' || :filter_condition || '
) T2
ON ' || :key_list || '
WHERE
COALESCE(TO_NCHAR(T1.' || :v_current_column || '), ''NULL'') <> COALESCE(TO_NCHAR(T2.' || :v_current_column || '), ''NULL'')
OR (T1.' || :v_current_column || ' IS NULL AND T2.' || :v_current_column || ' IS NOT NULL)
OR (T1.' || :v_current_column || ' IS NOT NULL AND T2.' || :v_current_column || ' IS NULL)';
END IF;

--SIGNAL SQL_ERROR_CODE 10004 SET MESSAGE_TEXT = ':sql_statement ' || :sql_statement;
EXECUTE IMMEDIATE :sql_statement;

-- Clear lookup variables
v_lookup_schema := NULL;
v_lookup_table := NULL;
v_source_column := NULL;
v_target_column := NULL;
v_lookup_exists := FALSE;
v_error_message := '';
END IF;
v_col_pos := v_col_next_pos + 1;
END WHILE;
END IF;

-- Insert results into target table
sql_statement := 'INSERT INTO "' || :target_schema || '"."' || :target_table || '" SELECT * FROM #temp_differences';
EXECUTE IMMEDIATE :sql_statement;

-- Clean up
DROP TABLE #temp_differences;
DROP TABLE #temp_exclude_columns;
DROP TABLE #dummy;
END;
