# HANA SQL table compare tool
LLM generated solution for comparing tables.  Primary Keys and columns are calculated/figured out at runtime.  specifically coded for the constraints of HDB 2.00.079.02.1734604810

# STEP 1: Build Control Tables & Stored Proc 
```
 CREATE_TABLES.SQL
 COMPARE_DYNAMIC_TABLES.SQL
 ```        
# STEP 2: Populate Tables That Drive The Comparison
populate FILTER_CONFIG with all filter criteria 
like certain company codes etc...   to be applied to the dynamic SQL.   If you leave FILTER_CONFIG empty all data will be compared.

```
-- Example data (flexible for any column)
INSERT INTO FILTER_CONFIG VALUES ('BUKRS', '1000');
INSERT INTO FILTER_CONFIG VALUES ('PORG', 'P001');
INSERT INTO FILTER_CONFIG VALUES ('LAND1', 'DE');
```
Next up, populate the LOOKUP_CONFIGS table if there are any lookup/translation tables involved in the comparison.  If table is left empty no lookup/translation tables will be involved in the comparison.

```
INSERT INTO LOOKUP_CONFIGS VALUES (
'YOUR_SCHEMA',
'TRANSLATION/LOOKUP TABLE NAME',
'COLUMN NAME USED IN TRANSLATION/LOOKUP ',
'COLUMN NAME IN YOUR TRANSLATION/LOOKUP TABLE FOR OLD VALUE',
'COLUMN NAME IN YOUR TRANSLATION/LOOKUP TABLE FOR OLD VALUE');
```
so in my case, I inserted a row to handle company code values changing from source system to target system:
```
INSERT INTO LOOKUP_CONFIGS VALUES (
'some_Schema',
'BUKRS_TRANSLATION',
'BUKRS',
'BUKRS_OLD',
'BUKRS_NEW');
```

OPTIONAL: then populate COMPARISON_CONTROL_TABLE with all tables you're wanting to compare.  In the case of a big migration of systems, I'm wanting to compare 1000+ tables for possible issues.

```

	 INSERT INTO "COMPARISON_CONTROL_TABLE" (
"TARGET_SCHEMA_NAME",
"TARGET_TABLE_NAME", -- Table on THIS system
"SOURCE_VIRTUAL_SCHEMA_NAME",
"SOURCE_VIRTUAL_TABLE_NAME", -- Virtual table pointing to remote system's table
"TARGET_SCHEMA",
"TARGET_TABLE",
"PRIMARY_KEY_COLUMNS", -- Critical for joining
"EXCLUDE_COLUMNS", -- Optional
"TARGET_SYSTEM_ALIAS", "SOURCE_SYSTEM_ALIAS", -- For reporting
"IS_ACTIVE"
) VALUES (
'SAPECC', -- Target: Local schema and table
'LFA1', 
'"SDA_INTERFACE"."SCHEMA_ON_REMOTE_BOX"',-- Source: Schema of virtual table
'LFA1', --  virtual table name
'YOUR_SCHEMA', -- Schema of results table
'COMPARE_RESULTS',  -- name of results table
'', -- PKs:  WILL BE REMOVED IN THE FUTURE, PKs are automatically calculated in the SP
'', -- Example columns to exclude (timestamps, user names)
'', '', -- System Aliases
TRUE -- Yes, compare this table
);

```


# STEP 3: Execute !

Execute MAIN_ORCHISTRATION.SQL if doing large batch comparisons (MAIN_ORCHISTRATION.SQL will use COMPARISON_CONTROL_TABLE to batch process ) or just call the procedure individually like the below:
```
CALL COMPARE_TABLES(
schema_name1 => 'SCHEMA1',
table_name1 => 'TABLE1',
schema_name2 => 'SCHEMA2', <-- if using SDA, put schema here
table_name2 => 'TABLE2',
target_schema => 'TARGET',
target_table => 'COMPARE_RESULTS',
exclude_columns => 'COLUMN_A,COLUMN_B'
```


```

and another example of me calling the stored procedure with an SDA remote table involved in the comparison:

```
CALL COMPARE_TABLES(
schema_name1 => 'sys1 schema',
table_name1 => 'LFA1',
schema_name2 => '"SDA_remote_interface"."schema"', <-- if using SDA, put schema here
table_name2 => 'LFA1',
target_schema => 'schema',
target_table => 'COMPARE_RESULTS',
exclude_columns => '
DTAWS,
ERDAT');

```



# STEP 4: Analyse results:

after the stored procedure finishes execution take a look at the results in table COMPARE_RESULTS.


Example: vendors that were created after I took a snapshot of the table a few days prior. 

 Purposly modifying data to trigger a non match
```
update LFA1_TEST -- my snapshot
set NAME1 = 'Waldo'
where lifnr in ('00455433330022442')
```

truncate table COMPARE_RESULTS

run it again:  CALL COMPARE_TABLES('schema','LFA1','schema','LFA1_TEST', 'ZDM_DATA','COMPARE_RESULTS');






