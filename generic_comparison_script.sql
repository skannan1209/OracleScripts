-- Generic Oracle PL/SQL Block for Data Change History
-- 
-- USAGE:
-- 1. Edit the USER CONFIGURATION section below.
-- 2. Run the script in an Oracle client (SQLPlus, SQL Developer, etc).
--
-- LOGIC:
-- Iterates through each column of the table (dynamically).
-- For each record identified by the primary key, it pulls the history of that column.
-- It compares the values chronologically to detect changes.
--
-- LIMITATIONS:
-- - Assumes the Primary Key is a single column.
-- - Assumes 'CHANGE_DATE_TIME' exists in the history table.
-- - Converts all data to VARCHAR2 for comparison (formats dates/numbers).

SET SERVEROUTPUT ON SIZE 100000;

DECLARE
    -- ==========================================
    -- USER CONFIGURATION
    -- ==========================================
    v_owner        VARCHAR2(30) := USER; -- Owner of the tables (defaults to current user)
    v_tab_main     VARCHAR2(30) := 'PLAN_PACKAGE_DETAIL';      -- Main Table Name
    v_tab_hist     VARCHAR2(30) := 'PLAN_PACKAGE_DETAIL_ARC';  -- History Table Name
    v_pk_col       VARCHAR2(30) := 'SEQ_ID';                   -- Primary Key Column Name
    v_date_col     VARCHAR2(30) := 'CHANGE_DATE_TIME';         -- History Date Column Name
    
    -- Optional: Set to a specific ID to filter, or NULL to check ALL rows
    -- Note: Treat as string. If number, just put '100'.
    v_target_pk_val VARCHAR2(100) := NULL; 
    
    -- ==========================================
    -- INTERNAL VARIABLES
    -- ==========================================
    TYPE t_cell_rec IS RECORD (
        change_date DATE,
        col_value   VARCHAR2(4000) -- Max size for typical display
    );
    TYPE t_cell_tab IS TABLE OF t_cell_rec;
    
    v_history     t_cell_tab;
    v_sql         VARCHAR2(32000);
    v_pk_cursor   SYS_REFCURSOR;
    v_pk_val      VARCHAR2(4000);
    
    v_prev_val    VARCHAR2(4000);
    v_curr_val    VARCHAR2(4000);
    v_prev_date   DATE;
    
    -- Helper to check if string values are different (handling NULLs)
    FUNCTION is_diff(val1 IN VARCHAR2, val2 IN VARCHAR2) RETURN BOOLEAN IS
    BEGIN
        RETURN (val1 IS NULL AND val2 IS NOT NULL) OR 
               (val1 IS NOT NULL AND val2 IS NULL) OR 
               (val1 != val2);
    END;

BEGIN
    DBMS_OUTPUT.PUT_LINE('Generating Change Report for ' || v_tab_main);
    DBMS_OUTPUT.PUT_LINE('PK_VALUE | COLUMN_NAME | OLD_VALUE | NEW_VALUE | CHANGE_DATE');
    DBMS_OUTPUT.PUT_LINE('-----------------------------------------------------------------------------------');

    -- 1. Outer Loop: Find all Primary Keys to process
    -- We select distinct PKs from the history table (since that's where changes are logged)
    if v_target_pk_val IS NOT NULL THEN
        v_sql := 'SELECT DISTINCT ' || v_pk_col || ' FROM ' || v_tab_hist || 
                 ' WHERE ' || v_pk_col || ' = :1';
        OPEN v_pk_cursor FOR v_sql USING v_target_pk_val;
    ELSE
        v_sql := 'SELECT DISTINCT ' || v_pk_col || ' FROM ' || v_tab_hist;
        OPEN v_pk_cursor FOR v_sql;
    END IF;

    LOOP
        FETCH v_pk_cursor INTO v_pk_val;
        EXIT WHEN v_pk_cursor%NOTFOUND;
        
        -- 2. Inner Loop: Iterate through all columns in the table
        -- We exclude the PK column and the Date column from comparison
        FOR r_col IN (
            SELECT column_name, data_type 
            FROM all_tab_columns 
            WHERE owner = UPPER(v_owner) 
              AND table_name = UPPER(v_tab_main)
              AND column_name NOT IN (UPPER(v_pk_col), UPPER(v_date_col))
            ORDER BY column_id
        ) LOOP
            
            -- 3. Dynamic SQL: Build the timeline for this specific column
            
            -- Note: We use TO_CHAR(col) to handle numbers/dates generically. 
            -- For Dates, we valid formatting.
            
            DECLARE
                v_col_expr VARCHAR2(100);
            BEGIN
                IF r_col.data_type LIKE '%DATE%' OR r_col.data_type LIKE '%TIMESTAMP%' THEN
                    v_col_expr := 'TO_CHAR(' || r_col.column_name || ', ''YYYY-MM-DD HH24:MI:SS'')';
                ELSE
                    v_col_expr := 'TO_CHAR(' || r_col.column_name || ')';
                END IF;

                v_sql := 'SELECT ' || v_date_col || ', ' || v_col_expr || ' FROM ' || v_tab_hist || 
                         ' WHERE ' || v_pk_col || ' = :id ' ||
                         ' UNION ALL ' ||
                         ' SELECT SYSDATE, ' || v_col_expr || ' FROM ' || v_tab_main || 
                         ' WHERE ' || v_pk_col || ' = :id ' ||
                         ' ORDER BY 1 ASC';

                -- Execute and bulk collect
                EXECUTE IMMEDIATE v_sql BULK COLLECT INTO v_history USING v_pk_val, v_pk_val;

                -- 4. Compare consecutive states
                IF v_history.COUNT > 1 THEN
                    FOR i IN 1 .. (v_history.COUNT - 1) LOOP
                        v_prev_val  := v_history(i).col_value;
                        v_curr_val  := v_history(i+1).col_value;
                        v_prev_date := v_history(i).change_date; -- The date the OLD value was archived
                        
                        -- Logic Check: 
                        -- In 'arc' tables, usually the row inserted is the OLD state *before* update.
                        -- So history(i) is OLD value. history(i+1) is NEW value (relative to that change).
                        -- The change happened at history(i).change_date.
                        
                        IF is_diff(v_prev_val, v_curr_val) THEN
                            DBMS_OUTPUT.PUT_LINE(
                                v_pk_val || ' | ' ||
                                r_col.column_name || ' | ' ||
                                NVL(v_prev_val, '(null)') || ' | ' ||
                                NVL(v_curr_val, '(null)') || ' | ' ||
                                TO_CHAR(v_prev_date, 'YYYY-MM-DD HH24:MI:SS')
                            );
                        END IF;
                    END LOOP;
                END IF;
            END;
            
        END LOOP; -- End Column Loop
        
    END LOOP; -- End PK Loop
    
    CLOSE v_pk_cursor;
    DBMS_OUTPUT.PUT_LINE('-----------------------------------------------------------------------------------');
END;
/
