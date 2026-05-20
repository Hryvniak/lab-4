-- =========================================================================
-- 1. ТРИГЕРИ АУДИТУ (Завдання 1)
-- =========================================================================

-- Тригер аудиту для таблиці PRESENTATION
CREATE OR REPLACE TRIGGER trg_audit_presentation
BEFORE INSERT OR UPDATE ON PRESENTATION
FOR EACH ROW
BEGIN
    IF INSERTING THEN
        :NEW.UCR := USER;
        :NEW.DCR := SYSDATE;
        :NEW.ULC := USER;
        :NEW.DLC := SYSDATE;
    ELSIF UPDATING THEN
        :NEW.UCR := :OLD.UCR;
        :NEW.DCR := :OLD.DCR;
        :NEW.ULC := USER;
        :NEW.DLC := SYSDATE;
    END IF;
END;
/

-- Тригер аудиту для таблиці SECTION
CREATE OR REPLACE TRIGGER trg_audit_section
BEFORE INSERT OR UPDATE ON SECTION
FOR EACH ROW
BEGIN
    IF INSERTING THEN
        :NEW.UCR := USER; :NEW.DCR := SYSDATE; :NEW.ULC := USER; :NEW.DLC := SYSDATE;
    ELSIF UPDATING THEN
        :NEW.UCR := :OLD.UCR; :NEW.DCR := :OLD.DCR; :NEW.ULC := USER; :NEW.DLC := SYSDATE;
    END IF;
END;
/

-- =========================================================================
-- 2. СУРОГАТНИЙ КЛЮЧ ТА АВТОІНКРЕМЕНТ (Завдання 2)
-- =========================================================================

-- Видаляємо стару послідовність, якщо вона вже існує, щоб уникнути помилок
BEGIN
   EXECUTE IMMEDIATE 'DROP SEQUENCE seq_speaker_id';
EXCEPTION WHEN OTHERS THEN NULL;
END;
/

-- Створюємо послідовність
CREATE SEQUENCE seq_speaker_id START WITH 1 INCREMENT BY 1 NOCACHE;
/

-- Тригер для автоматичного заповнення ID (SPEAKERID)
CREATE OR REPLACE TRIGGER trg_pk_speaker
BEFORE INSERT ON SPEAKER
FOR EACH ROW
WHEN (NEW.SPEAKERID IS NULL) 
BEGIN
    :NEW.SPEAKERID := seq_speaker_id.NEXTVAL;
END;
/

-- =========================================================================
-- 3. СКЛАДЕНИЙ ТРИГЕР (COMPOUND TRIGGER) ДЛЯ ОБМЕЖЕНЬ (Завдання 3)
-- =========================================================================

CREATE OR REPLACE TRIGGER trg_chk_presentation_rules
FOR INSERT OR UPDATE ON PRESENTATION
COMPOUND TRIGGER

    -- 1. Створюємо структуру для збереження даних під час операції
    TYPE t_pres_record IS RECORD (
        pres_id      PRESENTATION.PRESID%TYPE,
        section_id   PRESENTATION.SECTIONID%TYPE,
        speaker_id   PRESENTATION.SPEAKERID%TYPE,
        pres_time    PRESENTATION.PRESTIME%TYPE,
        duration_min PRESENTATION.DURATION_MIN%TYPE
    );
    TYPE t_pres_tab IS TABLE OF t_pres_record INDEX BY PLS_INTEGER;
    
    v_pres_list t_pres_tab;
    v_idx PLS_INTEGER := 0;
    v_conflict_count NUMBER;

    BEFORE STATEMENT IS
    BEGIN
        v_idx := 0;
        v_pres_list.DELETE;
    END BEFORE STATEMENT;

    -- 2. Збираємо дані рядка для обходу помилки Mutating Table
    AFTER EACH ROW IS
    BEGIN
        v_idx := v_idx + 1;
        v_pres_list(v_idx).pres_id      := :NEW.PRESID;
        v_pres_list(v_idx).section_id   := :NEW.SECTIONID;
        v_pres_list(v_idx).speaker_id   := :NEW.SPEAKERID;
        v_pres_list(v_idx).pres_time    := :NEW.PRESTIME;
        v_pres_list(v_idx).duration_min := :NEW.DURATION_MIN;
    END AFTER EACH ROW;

    -- 3. Перевіряємо правила після завершення оператора
    AFTER STATEMENT IS
        v_room SECTION.ROOM%TYPE;
    BEGIN
        FOR i IN 1 .. v_pres_list.COUNT LOOP
            
            -------------------------------------------------------------------
            -- ПРАВИЛО 1: За один день виступаючий може виступати тільки в 1 секції
            -------------------------------------------------------------------
            SELECT COUNT(*) INTO v_conflict_count
            FROM PRESENTATION p
            WHERE p.SPEAKERID = v_pres_list(i).speaker_id
              AND TRUNC(p.PRESTIME) = TRUNC(v_pres_list(i).pres_time)
              AND p.SECTIONID != v_pres_list(i).section_id
              AND p.PRESID != NVL(v_pres_list(i).pres_id, -1);

            IF v_conflict_count > 0 THEN
                RAISE_APPLICATION_ERROR(-20001, 'Помилка: Виступаючий не може брати участь у різних секціях в один і той самий день!');
            END IF;

            -------------------------------------------------------------------
            -- ПРАВИЛО 2: В одному приміщенні не можуть одночасно йти 2 секції
            -------------------------------------------------------------------
            -- Знаходимо приміщення (ROOM) для поточної секції з таблиці SECTION
            SELECT ROOM INTO v_room 
            FROM SECTION 
            WHERE SECTIONID = v_pres_list(i).section_id;

            -- Шукаємо накладання по часу з іншими секціями в цьому ж ROOM
            SELECT COUNT(*) INTO v_conflict_count
            FROM PRESENTATION p
            JOIN SECTION s ON p.SECTIONID = s.SECTIONID
            WHERE s.ROOM = v_room
              AND p.SECTIONID != v_pres_list(i).section_id
              AND p.PRESID != NVL(v_pres_list(i).pres_id, -1)
              AND p.PRESTIME < (v_pres_list(i).pres_time + (v_pres_list(i).duration_min / 1440))
              AND (p.PRESTIME + (p.DURATION_MIN / 1440)) > v_pres_list(i).pres_time;

            IF v_conflict_count > 0 THEN
                RAISE_APPLICATION_ERROR(-20002, 'Помилка: Накладання часу засідань в одному приміщенні!');
            END IF;

        END LOOP;
    END AFTER STATEMENT;
END trg_chk_presentation_rules;
/