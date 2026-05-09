/*Put your CREATE TABLE statements (and any other schema related definitions) here*/

/* Section 1 — Drop tables to reset schema */
DROP TABLE IF EXISTS ticket CASCADE;
DROP TABLE IF EXISTS gig_ticket CASCADE;
DROP TABLE IF EXISTS act_gig CASCADE;
DROP TABLE IF EXISTS gig CASCADE;
DROP TABLE IF EXISTS venue CASCADE;
DROP TABLE IF EXISTS act CASCADE;

/* Section 2 - Main table definitions */
CREATE TABLE act (
    actID       SERIAL PRIMARY KEY,
    actname     VARCHAR(100) UNIQUE,
    genre       VARCHAR(10),
    standardfee INTEGER CHECK (standardfee >= 0) -- fee cannot be negative
);

CREATE TABLE venue (
    venueID     SERIAL PRIMARY KEY,
    venuename   VARCHAR(100) UNIQUE,
    hirecost    INTEGER CHECK (hirecost >= 0), -- cost cannot be negative 
    capacity    INTEGER NOT NULL
);

CREATE TABLE gig (
    gigID       SERIAL PRIMARY KEY,
    venueID     INTEGER NOT NULL,
    gigtitle    VARCHAR(100),
    gigdatetime TIMESTAMP NOT NULL,
    gigstatus   VARCHAR(10) CHECK (gigstatus IN ('C', 'G')), -- C for cancelled, G for going ahead

    /* rule 12 where gigs must start between 09.00 am and 23.59 pm */
    CHECK (gigdatetime::time BETWEEN TIME '09:00' AND TIME '23:59'),

    FOREIGN KEY (venueID) REFERENCES venue(venueID)
);

CREATE TABLE act_gig (
    actID       INTEGER NOT NULL,
    gigID       INTEGER NOT NULL,
    actgigfee   INTEGER CHECK (actgigfee >= 0),
    ontime      TIMESTAMP NOT NULL,
    duration    INTEGER CHECK (duration BETWEEN 15 AND 90), -- rule 4 where performance duration between 15 and 90 mins

    FOREIGN KEY (actID) REFERENCES act(actID),
    FOREIGN KEY (gigID) REFERENCES gig(gigID),
    -- primary key ensures an act cannot start at the same time twice in the same gig
    PRIMARY KEY (actID, gigID, ontime)
);


CREATE TABLE gig_ticket (
    gigID     INTEGER NOT NULL,
    pricetype VARCHAR(2) NOT NULL,
    price     INTEGER NOT NULL CHECK (price >= 0),

    -- 'A' (Adult) tickets cannot be free or negative
    CHECK (NOT (pricetype = 'A' AND price <= 0)),

    FOREIGN KEY (gigID) REFERENCES gig(gigID),
    PRIMARY KEY (gigID, pricetype)
);

CREATE TABLE ticket (
    ticketID      SERIAL PRIMARY KEY,
    gigID         INTEGER NOT NULL,
    pricetype     VARCHAR(2) NOT NULL,
    cost          INTEGER CHECK (cost >= 0), -- cost can be 0 if cancelled
    customername  VARCHAR(100) NOT NULL,
    customeremail VARCHAR(100) NOT NULL,

    FOREIGN KEY (gigID, pricetype) REFERENCES gig_ticket(gigID, pricetype)
);

/* Section 3 — Business rule triggers */
/* Trigger 1 — Check act scheduling (overlap, travel time) -- enforcing rule 1 and 2 */
CREATE OR REPLACE FUNCTION check_act_rules()
    RETURNS TRIGGER
    LANGUAGE plpgsql
    AS $$
        DECLARE
            new_end TIMESTAMP;
            time_to_exclude TIMESTAMP;
        BEGIN
            new_end := NEW.ontime + (NEW.duration * INTERVAL '1 minute');

            -- Rule 1: Act overlapping check
            IF EXISTS (SELECT * FROM act_gig ag WHERE ag.gigID = NEW.gigID 
                -- Only exclude the row with current timing if this is an update function in gigsystem so it doesn't crash into itself
                AND NOT (TG_OP = 'UPDATE' AND ag.actid = OLD.actid AND ag.gigid = OLD.gigid AND ag.ontime = OLD.ontime)
                -- Act time overlap check
                AND ag.ontime < (NEW.ontime + NEW.duration * INTERVAL '1 minute') AND (ag.ontime + ag.duration * INTERVAL '1 minute') > NEW.ontime)
            THEN
                RAISE EXCEPTION 'Violating rule 1. Acts cannot overlap at same gig.';
            END IF;

            -- Rule 2: Ensuring there's time between travels
            IF EXISTS (SELECT * FROM act_gig ag JOIN gig g ON ag.gigID = g.gigID 
                WHERE ag.actID = NEW.actID AND g.gigstatus = 'G' AND ag.gigID <> NEW.gigID 
                -- check for travel time
                AND ag.ontime < (new_end + INTERVAL '60 minutes') AND (ag.ontime + ag.duration * INTERVAL '1 minute') > (NEW.ontime - INTERVAL '60 minutes'))
            THEN
                RAISE EXCEPTION 'Violating rule 2. Act needs 60 mins travel time.';
            END IF;

        RETURN NEW;
        END;
    $$;

CREATE TRIGGER trigger_act_constraints
BEFORE INSERT OR UPDATE ON act_gig
FOR EACH ROW EXECUTE FUNCTION check_act_rules();



/* Trigger 2: Venue must have 180 minute gap between gigs (Rule 6) */
CREATE OR REPLACE FUNCTION check_venue_gap()
    RETURNS TRIGGER
    LANGUAGE plpgsql
    AS $$
        BEGIN
            IF EXISTS (SELECT * FROM gig g WHERE g.venueID = NEW.venueID AND g.gigID <> NEW.gigID -- to idenfify other gigs at same venue
                -- Check if another gig exists within 180 mins of this gig time, and ensure its going ahead
                AND g.gigstatus = 'G' AND (g.gigdatetime BETWEEN NEW.gigdatetime - INTERVAL '180 minutes' AND NEW.gigdatetime + INTERVAL '180 minutes'))
            THEN
                RAISE EXCEPTION 'Violating rule 6. Venue needs 180 minute gap';
            END IF;

            RETURN NEW;
        END;
    $$;

CREATE TRIGGER trigger_venue_gap
BEFORE INSERT OR UPDATE ON gig
FOR EACH ROW EXECUTE FUNCTION check_venue_gap();


/* Trigger 3: Venue capacity check (Rule 9) */
CREATE OR REPLACE FUNCTION check_capacity()
    RETURNS TRIGGER
    LANGUAGE plpgsql
    AS $$
        DECLARE
            venue_capacity INTEGER;
            tickets_sold INTEGER;
        BEGIN
            -- Get the max capacity of this gig's venue
            SELECT v.capacity INTO venue_capacity FROM gig g
            JOIN venue v ON g.venueID = v.venueID WHERE g.gigID = NEW.gigID;

            -- Count current tickets sold
            SELECT COUNT(*) INTO tickets_sold FROM ticket WHERE gigID = NEW.gigID;

            -- Block insertion if capacity exceeded
            IF tickets_sold >= venue_capacity THEN
                RAISE EXCEPTION 'Violating rule 9. Venue capacity exceeded.';
            END IF;

            RETURN NEW;
        END;
    $$;

CREATE TRIGGER trigger_check_capacity
BEFORE INSERT ON ticket
FOR EACH ROW EXECUTE FUNCTION check_capacity();

/* Trigger 4 helper function. Full gig schedule validation (covering rule 4, 7, 8, 10, 11, 14) */
CREATE OR REPLACE FUNCTION check_gig_rules_logic(gigid_value INTEGER)
RETURNS VOID 
LANGUAGE plpgsql
AS $$
    BEGIN
        -- Rule 4 and 7. Intervals between acts (10-30 mins) and no back to back acts
        IF EXISTS (SELECT * FROM act_gig cur JOIN act_gig nxt ON nxt.gigid = cur.gigid
            -- Find the next act
            AND nxt.ontime = (SELECT MIN(ontime) FROM act_gig WHERE gigid = cur.gigid AND ontime > cur.ontime)
            -- Too short or too long gaps
            WHERE cur.gigid = gigid_value AND ((nxt.ontime > cur.ontime + cur.duration * INTERVAL '1 minute'
            AND (nxt.ontime - (cur.ontime + cur.duration * INTERVAL '1 minute')
            NOT BETWEEN INTERVAL '10 minutes' AND INTERVAL '30 minutes'))
            -- No gap (back to back) and same act playing twice
            OR (nxt.ontime = cur.ontime + cur.duration * INTERVAL '1 minute'
            AND nxt.actid = cur.actid))) 
        THEN
            RAISE EXCEPTION 'Violating rule 4 or 7. Invalid interval or repeated act with no break.';
        END IF;

        -- Rule 8. First act must start at gigdatetime
        IF EXISTS (SELECT g.gigid FROM gig g JOIN act_gig ag ON ag.gigid = g.gigid
            WHERE g.gigid = gigid_value GROUP BY g.gigid, g.gigdatetime HAVING MIN(ag.ontime) <> g.gigdatetime) 
        THEN
            RAISE EXCEPTION 'Violating rule 8. First act must start at gigdatetime';
        END IF;

        -- Rule 10. Final act must end at least 60 mins after gig start
        IF EXISTS (SELECT * FROM gig g JOIN (SELECT MAX(ontime + duration * INTERVAL '1 minute') AS final_end
                FROM act_gig ag WHERE ag.gigid = gigid_value) last_act_time ON true
                WHERE g.gigid = gigid_value AND last_act_time.final_end < g.gigdatetime + INTERVAL '60 minutes') 
        THEN
            RAISE EXCEPTION 'Violating rule 10. Gig must last at least 60 minutes.';
        END IF;

        -- Rule 11. Rock/Pop genres acts must finish by 23:00 pm, others by 01:00 am)
        IF EXISTS (SELECT * FROM gig g JOIN (SELECT MAX(ontime + ag.duration * INTERVAL '1 minute') AS final_end,
                COUNT(CASE WHEN a.genre IN ('Rock', 'Pop') THEN 1 END) AS restricted_count
                FROM act_gig ag JOIN act a ON ag.actid = a.actid WHERE ag.gigid = gigid_value) gig_final_act ON true 
                WHERE g.gigid = gigid_value AND gig_final_act.final_end >(date_trunc('day', g.gigdatetime) + 
                    -- If found any rock/pop acts, limit is 23 hours, else 25 hours
                    (CASE WHEN gig_final_act.restricted_count > 0 THEN INTERVAL '23 hours' ELSE INTERVAL '25 hours' END)))
        THEN
            RAISE EXCEPTION 'Violating rule 11. Gig runs past allowed time limits.';
        END IF;

        -- Rule 14. Skip cancelled gigs
        IF EXISTS (SELECT * FROM gig WHERE gigid = gigid_value AND gigstatus = 'C') THEN
            RETURN;
        END IF;

    END;
$$;


/* Section 4 — Views Tables */
/* View for task 4. To help determine if an act is a headline (acts_after = 0) */
CREATE VIEW view_act_schedule AS
SELECT ag.gigID, ag.actID, a.actName, ag.ontime, ag.duration,
    (SELECT COUNT(*) FROM act_gig ag2 WHERE ag2.gigID = ag.gigID 
     AND ag2.ontime > ag.ontime) AS subsequent_acts
FROM act_gig ag JOIN act a ON ag.actID = a.actID;

/* Task 5 View. Tickets needed to break even */
CREATE VIEW view_tickets_needed AS
SELECT g.gigID, GREATEST(0, CEIL(((v.hirecost + COALESCE(act_totals.fees, 0)) - COALESCE(ticket_totals.revenue, 0) )::numeric 
    / NULLIF(price_totals.min_price, 0))) AS tickets_needed FROM gig g JOIN venue v ON g.venueid = v.venueid
-- to find out total act fees
LEFT JOIN (SELECT gigID, SUM(distinct_fee) AS fees 
    FROM (SELECT gigID, actID, MAX(actgigfee) as distinct_fee FROM act_gig GROUP BY gigID, actID) as unique_acts 
    GROUP BY gigID) AS act_totals ON g.gigID = act_totals.gigID
-- to find out total revenue from tickets sold
LEFT JOIN (SELECT gigID, SUM(cost) AS revenue FROM ticket GROUP BY gigID) AS ticket_totals 
    ON g.gigID = ticket_totals.gigID
-- to find out cheapest ticket price
LEFT JOIN (SELECT gigID, MIN(price) AS min_price FROM gig_ticket WHERE price > 0 GROUP BY gigID) AS price_totals 
    ON g.gigID = price_totals.gigID WHERE g.gigstatus != 'C';


/* Task 6 Views (1/3). Headline gig details that identify the headline act for each gig. */
CREATE VIEW headline_gigs AS
SELECT g.gigid, a.actname, g.gigdatetime FROM gig g
JOIN act_gig ag ON g.gigid = ag.gigid JOIN act a ON a.actid = ag.actid
WHERE g.gigstatus = 'G' AND ag.ontime = (SELECT MAX(ontime) FROM act_gig WHERE gigid = g.gigid);

/* Task 6 View (2/3). Yearly sales performance */
CREATE VIEW headline_ticket_sales_yearly AS
SELECT hg.actname, TO_CHAR(hg.gigdatetime, 'YYYY') AS year_label, COUNT(t.ticketid) AS count_sold
FROM headline_gigs hg JOIN ticket t ON t.gigid = hg.gigid
GROUP BY hg.actname, TO_CHAR(hg.gigdatetime, 'YYYY');

/* Task 6 View (3/3). Total sales performance */
CREATE VIEW headline_ticket_sales_total AS
SELECT hg.actname, COUNT(t.ticketid) AS total_sold
FROM headline_gigs hg JOIN ticket t ON t.gigid = hg.gigid
GROUP BY hg.actname;


/* Task 7 View for regular customers. */
-- It matches customers who attended an act in most of the years that act headlined
CREATE VIEW headline_regulars AS
SELECT customers_act_attendance.actname, customers_act_attendance.customername, customers_act_attendance.total_tickets
    -- Count years a customer attended an act
FROM (SELECT hg.actname, t.customername, COUNT(DISTINCT EXTRACT(YEAR FROM hg.gigdatetime)) AS years_attended,
        COUNT(t.ticketid) AS total_tickets FROM headline_gigs hg 
        JOIN ticket t ON t.gigid = hg.gigid GROUP BY hg.actname, t.customername) customers_act_attendance
    -- Count total years the act has been active
        JOIN (SELECT actname, COUNT(DISTINCT EXTRACT(YEAR FROM gigdatetime)) AS total_years
        FROM headline_gigs GROUP BY actname) act_year_counts ON customers_act_attendance.actname = act_year_counts.actname
WHERE customers_act_attendance.years_attended = act_year_counts.total_years;


/* Task 8 View to match feasible venues with acts based on average ticket price */
CREATE VIEW avg_ticket_price AS
SELECT ROUND(AVG(t.cost)) AS avg_price FROM ticket t
JOIN gig g ON g.gigid = t.gigid WHERE g.gigstatus = 'G';

CREATE VIEW venue_act_feasible AS
-- The formula here calculates the tickets required
SELECT v.venuename, a.actname, CEIL((v.hirecost + a.standardfee) / avgp.avg_price)::int AS tickets_required
-- Cross here test all combinations of venues and acts
FROM venue v CROSS JOIN act a JOIN avg_ticket_price avgp ON true
WHERE CEIL((v.hirecost + a.standardfee) / avgp.avg_price) <= v.capacity;
