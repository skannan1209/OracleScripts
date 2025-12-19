-- Oracle PL/SQL Anonymous Block to Compare History and Current Data
-- This script compares the historic 'before' values in plan_package_detail_arc
-- with the subsequent state (either the next history record or the current table)
-- to identify what changed, the new value, and when it changed.

SET SERVEROUTPUT ON SIZE 100000;

DECLARE
    -- Cursor to get all unique Sequence IDs that have a history
    CURSOR c_seq_ids IS
        SELECT DISTINCT seq_id
        FROM plan_package_detail_arc
        ORDER BY seq_id;

    -- Record type to hold row data (mirroring the table structure of interest)
    TYPE t_row_data IS RECORD (
        seq_id           NUMBER,
        status           VARCHAR2(100), -- Adjust length as per actual schema
        package_id       NUMBER,
        change_date_time DATE
    );

    -- Collection to hold the ordered timeline of a row
    TYPE t_row_tab IS TABLE OF t_row_data;
    v_timeline t_row_tab;

    -- Local variables for current table data
    v_curr_rec t_row_data;
    
    -- Variables for comparison
    v_old_rec t_row_data;
    v_new_rec t_row_data;
    
    -- Helper function to safely compare values handling NULLs
    FUNCTION is_diff(val1 IN VARCHAR2, val2 IN VARCHAR2) RETURN BOOLEAN IS
    BEGIN
        RETURN (val1 IS NULL AND val2 IS NOT NULL) OR 
               (val1 IS NOT NULL AND val2 IS NULL) OR 
               (val1 != val2);
    END;

    FUNCTION is_diff_num(val1 IN NUMBER, val2 IN NUMBER) RETURN BOOLEAN IS
    BEGIN
        RETURN (val1 IS NULL AND val2 IS NOT NULL) OR 
               (val1 IS NOT NULL AND val2 IS NULL) OR 
               (val1 != val2);
    END;

BEGIN
    DBMS_OUTPUT.PUT_LINE('-----------------------------------------------------------------------------------');
    DBMS_OUTPUT.PUT_LINE('DATA CHANGE REPORT');
    DBMS_OUTPUT.PUT_LINE('SEQ_ID | CHANGED_COLUMN | OLD_VALUE | NEW_VALUE | CHANGE_DATE');
    DBMS_OUTPUT.PUT_LINE('-----------------------------------------------------------------------------------');

    FOR r_seq IN c_seq_ids LOOP
        -- 1. Fetch all history records for this ID, ordered by time
        -- These represent the "OLD" values captured at the moment of change
        SELECT seq_id, status, package_id, change_date_time
        BULK COLLECT INTO v_timeline
        FROM plan_package_detail_arc
        WHERE seq_id = r_seq.seq_id
        ORDER BY change_date_time ASC;

        -- 2. Fetch the current state from the main table
        -- We treat this as the final state in the timeline
        BEGIN
            SELECT seq_id, status, package_id, SYSDATE -- SYSDATE is placeholder, not used for "change date" of the final state
            INTO v_curr_rec
            FROM plan_package_detail
            WHERE seq_id = r_seq.seq_id;
            
            -- Add current state to the end of our timeline collection for easier looping
            v_timeline.EXTEND;
            v_timeline(v_timeline.LAST) := v_curr_rec;
            
        EXCEPTION
            WHEN NO_DATA_FOUND THEN
                -- If row is deleted from main table, we might only have history. 
                -- Logic depends on reqs. Assuming seq_id still exists or we skip.
                -- For this script, we'll skip if not in main table.
                CONTINUE;
        END;

        -- 3. Iterate through the timeline to compare Old vs New
        -- We loop from the first history record up to the second-to-last record.
        -- We compare Record(i) with Record(i+1).
        -- Record(i) is the OLD value captured at Time T.
        -- Record(i+1) (whether history or current) represents the NEW value resulting from that change.
        
        IF v_timeline.COUNT > 1 THEN
            FOR i IN 1 .. (v_timeline.COUNT - 1) LOOP
                v_old_rec := v_timeline(i);
                v_new_rec := v_timeline(i+1);
                
                -- Compare Status
                IF is_diff(v_old_rec.status, v_new_rec.status) THEN
                    DBMS_OUTPUT.PUT_LINE(
                        r_seq.seq_id || ' | ' ||
                        'STATUS' || ' | ' ||
                        NVL(v_old_rec.status, '(null)') || ' | ' ||
                        NVL(v_new_rec.status, '(null)') || ' | ' ||
                        TO_CHAR(v_old_rec.change_date_time, 'YYYY-MM-DD HH24:MI:SS')
                    );
                END IF;

                -- Compare Package ID
                IF is_diff_num(v_old_rec.package_id, v_new_rec.package_id) THEN
                    DBMS_OUTPUT.PUT_LINE(
                        r_seq.seq_id || ' | ' ||
                        'PACKAGE_ID' || ' | ' ||
                        NVL(TO_CHAR(v_old_rec.package_id), '(null)') || ' | ' ||
                        NVL(TO_CHAR(v_new_rec.package_id), '(null)') || ' | ' ||
                        TO_CHAR(v_old_rec.change_date_time, 'YYYY-MM-DD HH24:MI:SS')
                    );
                END IF;

            END LOOP;
        END IF;
        
        v_timeline.DELETE; -- Clean up for next iteration
    END LOOP;
    
    DBMS_OUTPUT.PUT_LINE('-----------------------------------------------------------------------------------');
END;
/
