-- =============================================================================
-- IPL DATA PIPELINE - ANALYTICS LAYER
-- Database : IPL_ANALYTICS
-- Schemas  : DIM  (dimension tables)
--            FACT (fact tables)
-- Source   : IPL.STG.STG_DELIVERIES
--
-- Dimensions
--   DIM_DATE      - Calendar date attributes
--   DIM_SEASON    - IPL season lookup
--   DIM_VENUE     - Ground / city
--   DIM_TEAM      - Franchise names
--   DIM_PLAYER    - SCD Type 2 — tracks team changes across seasons
--   DIM_MATCH     - One row per match (match metadata)
--
-- Facts
--   FACT_DELIVERY - Ball-by-ball (finest grain)
-- =============================================================================

CREATE DATABASE IF NOT EXISTS IPL;
USE DATABASE IPL;

CREATE SCHEMA IF NOT EXISTS DIM;
CREATE SCHEMA IF NOT EXISTS FACT;


-- =============================================================================
--  DIMENSION TABLES
-- =============================================================================

-- -----------------------------------------------------------------------------
-- DIM_DATE  ─  Calendar attributes for every match date
-- Surrogate key: DATE_SK in YYYYMMDD integer format (e.g. 20080418)
-- -----------------------------------------------------------------------------
CREATE OR REPLACE TABLE DIM.DIM_DATE (
    DATE_SK         NUMBER(8)       NOT NULL    CONSTRAINT PK_DIM_DATE PRIMARY KEY,
    FULL_DATE       DATE            NOT NULL,
    DAY_OF_WEEK     NUMBER(1)       NOT NULL,   -- 0 = Sunday
    DAY_NAME        VARCHAR(10)     NOT NULL,
    DAY_OF_MONTH    NUMBER(2)       NOT NULL,
    WEEK_OF_YEAR    NUMBER(2)       NOT NULL,
    MONTH_NUM       NUMBER(2)       NOT NULL,
    MONTH_NAME      VARCHAR(10)     NOT NULL,
    QUARTER         NUMBER(1)       NOT NULL,
    YEAR            NUMBER(4)       NOT NULL,
    IS_WEEKEND      BOOLEAN         NOT NULL
);

INSERT INTO DIM.DIM_DATE
SELECT DISTINCT
    TO_NUMBER(TO_CHAR(MATCH_DATE, 'YYYYMMDD'))                      AS DATE_SK,
    MATCH_DATE                                                      AS FULL_DATE,
    DAYOFWEEK(MATCH_DATE)                                           AS DAY_OF_WEEK,
    DAYNAME(MATCH_DATE)                                             AS DAY_NAME,
    DAY(MATCH_DATE)                                                 AS DAY_OF_MONTH,
    WEEKOFYEAR(MATCH_DATE)                                          AS WEEK_OF_YEAR,
    MONTH(MATCH_DATE)                                               AS MONTH_NUM,
    MONTHNAME(MATCH_DATE)                                           AS MONTH_NAME,
    QUARTER(MATCH_DATE)                                             AS QUARTER,
    YEAR(MATCH_DATE)                                                AS YEAR,
    CASE WHEN DAYOFWEEK(MATCH_DATE) IN (0, 6) THEN TRUE ELSE FALSE END AS IS_WEEKEND
FROM IPL.STG.STG_DELIVERIES
ORDER BY FULL_DATE;


-- -----------------------------------------------------------------------------
-- DIM_SEASON  ─  One row per IPL season
-- -----------------------------------------------------------------------------
CREATE OR REPLACE TABLE DIM.DIM_SEASON (
    SEASON_SK       NUMBER(4)       NOT NULL    CONSTRAINT PK_DIM_SEASON PRIMARY KEY,
    SEASON          NUMBER(4)       NOT NULL    UNIQUE,
    SEASON_LABEL    VARCHAR(30)     NOT NULL    -- e.g. 'IPL 2008'
);

INSERT INTO DIM.DIM_SEASON
SELECT DISTINCT
    SEASON                                                          AS SEASON_SK,
    SEASON,
    'IPL ' || SEASON                                                AS SEASON_LABEL
FROM IPL.STG.STG_DELIVERIES
ORDER BY SEASON;


-- -----------------------------------------------------------------------------
-- DIM_VENUE  ─  Grounds where matches were played
-- -----------------------------------------------------------------------------
CREATE OR REPLACE TABLE DIM.DIM_VENUE (
    VENUE_SK        NUMBER          NOT NULL    AUTOINCREMENT
                                    CONSTRAINT PK_DIM_VENUE PRIMARY KEY,
    VENUE_NAME      VARCHAR(200)    NOT NULL,
    CITY            VARCHAR(100),
    COUNTRY         VARCHAR(50)     DEFAULT 'India'
);

INSERT INTO DIM.DIM_VENUE (VENUE_NAME, CITY)
SELECT DISTINCT
    VENUE,
    CITY
FROM IPL.STG.STG_DELIVERIES
WHERE VENUE IS NOT NULL
ORDER BY VENUE;


-- -----------------------------------------------------------------------------
-- DIM_TEAM  ─  All IPL franchise names (historical + current)
-- -----------------------------------------------------------------------------
CREATE OR REPLACE TABLE DIM.DIM_TEAM (
    TEAM_SK         NUMBER          NOT NULL    AUTOINCREMENT
                                    CONSTRAINT PK_DIM_TEAM PRIMARY KEY,
    TEAM_NAME       VARCHAR(100)    NOT NULL    UNIQUE
);

INSERT INTO DIM.DIM_TEAM (TEAM_NAME)
SELECT DISTINCT BATTING_TEAM  AS TEAM_NAME FROM IPL.STG.STG_DELIVERIES
UNION
SELECT DISTINCT BOWLING_TEAM               FROM IPL.STG.STG_DELIVERIES
ORDER BY 1;


-- -----------------------------------------------------------------------------
-- DIM_PLAYER  ─  SCD Type 2  (one record per player-team-stint)
--
-- Natural key : PLAYER_NAME
-- SCD logic   : A new record is created each time a player switches franchise.
--               EFFECTIVE_FROM_SEASON / EFFECTIVE_TO_SEASON define the window.
--               IS_CURRENT = TRUE identifies the active record.
--
-- Derivation  : The "primary" team per season is the franchise a player bowled
--               or batted the most deliveries for that season.
-- -----------------------------------------------------------------------------
CREATE OR REPLACE TABLE DIM.DIM_PLAYER (
    PLAYER_SK               NUMBER          NOT NULL    AUTOINCREMENT
                                            CONSTRAINT PK_DIM_PLAYER PRIMARY KEY,
    PLAYER_NAME             VARCHAR(100)    NOT NULL,
    TEAM_NAME               VARCHAR(100)    NOT NULL,
    EFFECTIVE_FROM_SEASON   NUMBER(4)       NOT NULL,
    EFFECTIVE_TO_SEASON     NUMBER(4),      -- NULL = current / still active
    IS_CURRENT              BOOLEAN         NOT NULL    DEFAULT TRUE,
    CREATED_AT              TIMESTAMP       NOT NULL    DEFAULT CURRENT_TIMESTAMP()
);

INSERT INTO DIM.DIM_PLAYER (PLAYER_NAME, TEAM_NAME, EFFECTIVE_FROM_SEASON, EFFECTIVE_TO_SEASON, IS_CURRENT)
WITH player_season_deliveries AS (
    -- Deliveries as batter
    SELECT BATTER AS PLAYER_NAME, BATTING_TEAM AS TEAM_NAME, SEASON, COUNT(*) AS DLVS
    FROM IPL.STG.STG_DELIVERIES
    GROUP BY BATTER, BATTING_TEAM, SEASON
    UNION ALL
    -- Deliveries as bowler
    SELECT BOWLER, BOWLING_TEAM, SEASON, COUNT(*)
    FROM IPL.STG.STG_DELIVERIES
    GROUP BY BOWLER, BOWLING_TEAM, SEASON
),
player_primary_team AS (
    -- Pick team with the most deliveries per player per season
    SELECT PLAYER_NAME, TEAM_NAME, SEASON
    FROM (
        SELECT
            PLAYER_NAME, TEAM_NAME, SEASON,
            ROW_NUMBER() OVER (
                PARTITION BY PLAYER_NAME, SEASON
                ORDER BY SUM(DLVS) DESC
            ) AS RN
        FROM player_season_deliveries
        GROUP BY PLAYER_NAME, TEAM_NAME, SEASON
    )
    WHERE RN = 1
),
player_scd AS (
    -- Build SCD2 records: new record only when team changes
    SELECT
        PLAYER_NAME,
        TEAM_NAME,
        SEASON                                                          AS EFFECTIVE_FROM_SEASON,
        -- Close the previous record at the season before the next stint starts
        LEAD(SEASON) OVER (PARTITION BY PLAYER_NAME ORDER BY SEASON) - 1
                                                                        AS EFFECTIVE_TO_SEASON,
        CASE
            WHEN LEAD(SEASON) OVER (PARTITION BY PLAYER_NAME ORDER BY SEASON) IS NULL
            THEN TRUE ELSE FALSE
        END                                                             AS IS_CURRENT
    FROM player_primary_team
    QUALIFY
        -- Only emit a row when the team is different from the preceding season
        TEAM_NAME != LAG(TEAM_NAME, 1, '~~NONE~~') OVER (
            PARTITION BY PLAYER_NAME ORDER BY SEASON
        )
)
SELECT PLAYER_NAME, TEAM_NAME, EFFECTIVE_FROM_SEASON, EFFECTIVE_TO_SEASON, IS_CURRENT
FROM player_scd
ORDER BY PLAYER_NAME, EFFECTIVE_FROM_SEASON;


-- -----------------------------------------------------------------------------
-- DIM_MATCH  ─  One row per match (match-level metadata)
-- -----------------------------------------------------------------------------
CREATE OR REPLACE TABLE DIM.DIM_MATCH (
    MATCH_SK                NUMBER          NOT NULL    AUTOINCREMENT
                                            CONSTRAINT PK_DIM_MATCH PRIMARY KEY,
    MATCH_ID                NUMBER          NOT NULL    UNIQUE,
    DATE_SK                 NUMBER(8)       NOT NULL,   -- FK → DIM_DATE
    SEASON_SK               NUMBER(4)       NOT NULL,   -- FK → DIM_SEASON
    VENUE_SK                NUMBER          NOT NULL,   -- FK → DIM_VENUE
    EVENT_NAME              VARCHAR(100),
    MATCH_TYPE              VARCHAR(20),
    BATTING_FIRST_TEAM      VARCHAR(100),
    BATTING_SECOND_TEAM     VARCHAR(100),
    TOSS_WINNER             VARCHAR(100),
    TOSS_DECISION           VARCHAR(20),
    MATCH_WON_BY            VARCHAR(100),
    WIN_OUTCOME             VARCHAR(100),
    RESULT_TYPE             VARCHAR(50),
    METHOD                  VARCHAR(50),    -- DLS etc.
    PLAYER_OF_MATCH         VARCHAR(100),
    SUPEROVER_WINNER        VARCHAR(100),
    EVENT_MATCH_NO_OR_STAGE VARCHAR(50),
    GENDER                  VARCHAR(10),
    TEAM_TYPE               VARCHAR(20)
);

INSERT INTO DIM.DIM_MATCH (
    MATCH_ID, DATE_SK, SEASON_SK, VENUE_SK,
    EVENT_NAME, MATCH_TYPE,
    BATTING_FIRST_TEAM, BATTING_SECOND_TEAM,
    TOSS_WINNER, TOSS_DECISION,
    MATCH_WON_BY, WIN_OUTCOME, RESULT_TYPE, METHOD,
    PLAYER_OF_MATCH, SUPEROVER_WINNER,
    EVENT_MATCH_NO_OR_STAGE, GENDER, TEAM_TYPE
)
WITH match_meta AS (
    SELECT
        MATCH_ID,
        TO_NUMBER(TO_CHAR(MATCH_DATE, 'YYYYMMDD'))                  AS DATE_SK,
        SEASON                                                      AS SEASON_SK,
        VENUE,
        CITY,
        EVENT_NAME,
        MATCH_TYPE,
        TOSS_WINNER,
        TOSS_DECISION,
        MATCH_WON_BY,
        WIN_OUTCOME,
        RESULT_TYPE,
        METHOD,
        PLAYER_OF_MATCH,
        SUPEROVER_WINNER,
        EVENT_MATCH_NO_OR_STAGE,
        GENDER,
        TEAM_TYPE
    FROM IPL.STG.STG_DELIVERIES
    QUALIFY ROW_NUMBER() OVER (PARTITION BY MATCH_ID ORDER BY INNINGS, OVER_NUM, BALL_NUM) = 1
),
innings_teams AS (
    SELECT
        MATCH_ID,
        MAX(CASE WHEN INNINGS = 1 THEN BATTING_TEAM END)            AS BATTING_FIRST_TEAM,
        MAX(CASE WHEN INNINGS = 2 THEN BATTING_TEAM END)            AS BATTING_SECOND_TEAM
    FROM IPL.STG.STG_DELIVERIES
    GROUP BY MATCH_ID
)
SELECT
    m.MATCH_ID,
    m.DATE_SK,
    m.SEASON_SK,
    v.VENUE_SK,
    m.EVENT_NAME,
    m.MATCH_TYPE,
    i.BATTING_FIRST_TEAM,
    i.BATTING_SECOND_TEAM,
    m.TOSS_WINNER,
    m.TOSS_DECISION,
    m.MATCH_WON_BY,
    m.WIN_OUTCOME,
    m.RESULT_TYPE,
    m.METHOD,
    m.PLAYER_OF_MATCH,
    m.SUPEROVER_WINNER,
    m.EVENT_MATCH_NO_OR_STAGE,
    m.GENDER,
    m.TEAM_TYPE
FROM match_meta m
JOIN DIM.DIM_VENUE  v ON v.VENUE_NAME = m.VENUE
JOIN innings_teams  i ON i.MATCH_ID   = m.MATCH_ID;


-- =============================================================================
--  FACT TABLES
-- =============================================================================

-- -----------------------------------------------------------------------------
-- FACT_DELIVERY  ─  Ball-by-ball (finest grain: one row per delivery)
--
-- Foreign Keys:
--   MATCH_SK         → DIM_MATCH
--   DATE_SK          → DIM_DATE
--   SEASON_SK        → DIM_SEASON
--   VENUE_SK         → DIM_VENUE
--   BATTING_TEAM_SK  → DIM_TEAM
--   BOWLING_TEAM_SK  → DIM_TEAM
--   BATTER_PLAYER_SK → DIM_PLAYER  (SCD2 lookup via season range)
--   BOWLER_PLAYER_SK → DIM_PLAYER  (SCD2 lookup via season range)
-- -----------------------------------------------------------------------------
CREATE OR REPLACE TABLE FACT.FACT_DELIVERY (
    DELIVERY_SK         NUMBER          NOT NULL    AUTOINCREMENT
                                        CONSTRAINT PK_FACT_DELIVERY PRIMARY KEY,

    -- ── Foreign Keys ────────────────────────────────────────────────────────
    MATCH_SK            NUMBER          NOT NULL,
    DATE_SK             NUMBER(8)       NOT NULL,
    SEASON_SK           NUMBER(4)       NOT NULL,
    VENUE_SK            NUMBER          NOT NULL,
    BATTING_TEAM_SK     NUMBER          NOT NULL,
    BOWLING_TEAM_SK     NUMBER          NOT NULL,
    BATTER_PLAYER_SK    NUMBER          NOT NULL,
    BOWLER_PLAYER_SK    NUMBER          NOT NULL,

    -- ── Degenerate Dimensions (low-cardinality, no separate dim needed) ─────
    MATCH_ID            NUMBER          NOT NULL,
    INNINGS             NUMBER(1)       NOT NULL,
    OVER_NUM            NUMBER(2)       NOT NULL,
    BALL_NUM            NUMBER(2)       NOT NULL,
    BAT_POS             NUMBER(2),
    EXTRA_TYPE          VARCHAR(20),
    WICKET_KIND         VARCHAR(50),
    PLAYER_OUT          VARCHAR(100),
    FIELDERS            VARCHAR(200),
    TEAM_REVIEWED       VARCHAR(100),
    REVIEW_DECISION     VARCHAR(50),
    NEW_BATTER          VARCHAR(100),

    -- ── Measures: Runs ───────────────────────────────────────────────────────
    RUNS_BATTER         NUMBER(2)       NOT NULL    DEFAULT 0,
    RUNS_EXTRAS         NUMBER(2)       NOT NULL    DEFAULT 0,
    RUNS_TOTAL          NUMBER(2)       NOT NULL    DEFAULT 0,
    RUNS_BOWLER         NUMBER(2)       NOT NULL    DEFAULT 0,
    RUNS_TARGET         NUMBER,         -- only set for 2nd innings first ball

    -- ── Measures: Boolean Flags ──────────────────────────────────────────────
    VALID_BALL          BOOLEAN         NOT NULL,
    IS_WICKET           BOOLEAN         NOT NULL    DEFAULT FALSE,
    IS_BOUNDARY_4       BOOLEAN         NOT NULL    DEFAULT FALSE,
    IS_BOUNDARY_6       BOOLEAN         NOT NULL    DEFAULT FALSE,
    RUNS_NOT_BOUNDARY   BOOLEAN         NOT NULL    DEFAULT FALSE,
    BOWLER_WICKET       BOOLEAN         NOT NULL    DEFAULT FALSE,
    STRIKER_OUT         BOOLEAN         NOT NULL    DEFAULT FALSE,
    REVIEW_BATTER       VARCHAR(100),
    UMPIRES_CALL        BOOLEAN,

    -- ── Measures: Running Scorecard State at This Delivery ───────────────────
    TEAM_RUNS           NUMBER          NOT NULL    DEFAULT 0,
    TEAM_BALLS          NUMBER          NOT NULL    DEFAULT 0,
    TEAM_WICKET         NUMBER          NOT NULL    DEFAULT 0,
    BATTER_RUNS         NUMBER          NOT NULL    DEFAULT 0,
    BATTER_BALLS        NUMBER          NOT NULL    DEFAULT 0,

    -- ── Metadata ────────────────────────────────────────────────────────────
    _LOAD_TIMESTAMP     TIMESTAMP       NOT NULL    DEFAULT CURRENT_TIMESTAMP()
);

INSERT INTO FACT.FACT_DELIVERY (
    MATCH_SK, DATE_SK, SEASON_SK, VENUE_SK,
    BATTING_TEAM_SK, BOWLING_TEAM_SK,
    BATTER_PLAYER_SK, BOWLER_PLAYER_SK,
    MATCH_ID, INNINGS, OVER_NUM, BALL_NUM, BAT_POS,
    EXTRA_TYPE, WICKET_KIND, PLAYER_OUT, FIELDERS,
    TEAM_REVIEWED, REVIEW_DECISION, NEW_BATTER,
    RUNS_BATTER, RUNS_EXTRAS, RUNS_TOTAL, RUNS_BOWLER,
    VALID_BALL, IS_WICKET, IS_BOUNDARY_4, IS_BOUNDARY_6,
    RUNS_NOT_BOUNDARY, BOWLER_WICKET, STRIKER_OUT,
    REVIEW_BATTER, UMPIRES_CALL,
    TEAM_RUNS, TEAM_BALLS, TEAM_WICKET,
    BATTER_RUNS, BATTER_BALLS, RUNS_TARGET
)
SELECT
    dm.MATCH_SK,
    TO_NUMBER(TO_CHAR(s.MATCH_DATE, 'YYYYMMDD'))                    AS DATE_SK,
    s.SEASON                                                        AS SEASON_SK,
    v.VENUE_SK,
    bat_t.TEAM_SK                                                   AS BATTING_TEAM_SK,
    bowl_t.TEAM_SK                                                  AS BOWLING_TEAM_SK,
    bat_p.PLAYER_SK                                                 AS BATTER_PLAYER_SK,
    bowl_p.PLAYER_SK                                                AS BOWLER_PLAYER_SK,

    s.MATCH_ID,
    s.INNINGS,
    s.OVER_NUM,
    s.BALL_NUM,
    s.BAT_POS,
    s.EXTRA_TYPE,
    s.WICKET_KIND,
    s.PLAYER_OUT,
    s.FIELDERS,
    s.TEAM_REVIEWED,
    s.REVIEW_DECISION,
    s.NEW_BATTER,

    s.RUNS_BATTER,
    s.RUNS_EXTRAS,
    s.RUNS_TOTAL,
    s.RUNS_BOWLER,
    s.VALID_BALL,
    s.IS_WICKET,
    s.IS_BOUNDARY_4,
    s.IS_BOUNDARY_6,
    s.RUNS_NOT_BOUNDARY,
    s.BOWLER_WICKET,
    s.STRIKER_OUT,
    s.REVIEW_BATTER,
    s.UMPIRES_CALL,

    s.TEAM_RUNS,
    s.TEAM_BALLS,
    s.TEAM_WICKET,
    s.BATTER_RUNS,
    s.BATTER_BALLS,
    s.RUNS_TARGET

FROM IPL.STG.STG_DELIVERIES         s

-- Resolve match surrogate key
JOIN DIM.DIM_MATCH                          dm
    ON  dm.MATCH_ID     = s.MATCH_ID

-- Resolve venue surrogate key
JOIN DIM.DIM_VENUE                          v
    ON  v.VENUE_NAME    = s.VENUE

-- Resolve team surrogate keys
JOIN DIM.DIM_TEAM                           bat_t
    ON  bat_t.TEAM_NAME = s.BATTING_TEAM
JOIN DIM.DIM_TEAM                           bowl_t
    ON  bowl_t.TEAM_NAME = s.BOWLING_TEAM

-- Resolve batter via SCD2 (season range lookup)
JOIN DIM.DIM_PLAYER                         bat_p
    ON  bat_p.PLAYER_NAME = s.BATTER
    AND s.SEASON BETWEEN bat_p.EFFECTIVE_FROM_SEASON
                     AND NVL(bat_p.EFFECTIVE_TO_SEASON, 9999)

-- Resolve bowler via SCD2 (season range lookup)
JOIN DIM.DIM_PLAYER                         bowl_p
    ON  bowl_p.PLAYER_NAME = s.BOWLER
    AND s.SEASON BETWEEN bowl_p.EFFECTIVE_FROM_SEASON
                     AND NVL(bowl_p.EFFECTIVE_TO_SEASON, 9999);


-- -----------------------------------------------------------------------------
-- Quick row-count sanity checks
-- -----------------------------------------------------------------------------
SELECT 'DIM_DATE'    AS TABLE_NAME, COUNT(*) AS "ROWS" FROM DIM.DIM_DATE     UNION ALL
SELECT 'DIM_SEASON',               COUNT(*)         FROM DIM.DIM_SEASON   UNION ALL
SELECT 'DIM_VENUE',                COUNT(*)         FROM DIM.DIM_VENUE    UNION ALL
SELECT 'DIM_TEAM',                 COUNT(*)         FROM DIM.DIM_TEAM     UNION ALL
SELECT 'DIM_PLAYER',               COUNT(*)         FROM DIM.DIM_PLAYER   UNION ALL
SELECT 'DIM_MATCH',                COUNT(*)         FROM DIM.DIM_MATCH    UNION ALL
SELECT 'FACT_DELIVERY',            COUNT(*)         FROM FACT.FACT_DELIVERY
ORDER BY TABLE_NAME;
