-- =============================================================================
-- IPL DATA PIPELINE - STAGING LAYER
-- Database : IPL_STAGING
-- Schema   : STG
-- Source   : IPL.RAW.IPL_RAW  (existing raw table)
-- Purpose  : Typed, cleaned, and enriched delivery data
-- =============================================================================

CREATE DATABASE IF NOT EXISTS IPL;
USE DATABASE IPL;

CREATE SCHEMA IF NOT EXISTS STG;
USE SCHEMA STG;

-- -----------------------------------------------------------------------------
-- STG_DELIVERIES
-- One row per ball. Casts types, normalises NULLs, derives boundary/wicket flags.
-- -----------------------------------------------------------------------------
CREATE OR REPLACE TABLE STG.STG_DELIVERIES AS
SELECT
    -- ── Match identifiers ───────────────────────────────────────────────────
    MATCH_ID,
    DATE                                                            AS MATCH_DATE,
    MATCH_TYPE,
    EVENT_NAME,
    SEASON,
    EVENT_MATCH_NO_OR_STAGE,

    -- ── Innings & delivery position ─────────────────────────────────────────
    INNINGS,
    OVER                                                            AS OVER_NUM,
    BALL                                                            AS BALL_NUM,

    -- ── Batting ─────────────────────────────────────────────────────────────
    BATTER,
    BAT_POS,
    NON_STRIKER,
    NON_STRIKER_POS,
    BATTING_TEAM,

    -- ── Bowling ─────────────────────────────────────────────────────────────
    BOWLER,
    BOWLING_TEAM,

    -- ── Delivery outcomes ───────────────────────────────────────────────────
    VALID_BALL,
    RUNS_BATTER,
    RUNS_EXTRAS,
    RUNS_TOTAL,
    RUNS_BOWLER,
    RUNS_NOT_BOUNDARY,
    NULLIF(TRIM(EXTRA_TYPE), '')                                    AS EXTRA_TYPE,

    -- Derived boundary flags
    CASE
        WHEN RUNS_BATTER = 4 AND RUNS_NOT_BOUNDARY = FALSE THEN TRUE
        ELSE FALSE
    END                                                             AS IS_BOUNDARY_4,
    CASE
        WHEN RUNS_BATTER = 6 AND RUNS_NOT_BOUNDARY = FALSE THEN TRUE
        ELSE FALSE
    END                                                             AS IS_BOUNDARY_6,

    -- ── Wicket ──────────────────────────────────────────────────────────────
    NULLIF(TRIM(WICKET_KIND), '')                                   AS WICKET_KIND,
    NULLIF(TRIM(PLAYER_OUT), '')                                    AS PLAYER_OUT,
    NULLIF(TRIM(FIELDERS), '')                                      AS FIELDERS,
    CASE
        WHEN WICKET_KIND IS NOT NULL AND TRIM(WICKET_KIND) != '' THEN TRUE
        ELSE FALSE
    END                                                             AS IS_WICKET,
    BOWLER_WICKET,
    STRIKER_OUT,

    -- ── Review ──────────────────────────────────────────────────────────────
    REVIEW_BATTER,
    NULLIF(TRIM(TEAM_REVIEWED), '')                                 AS TEAM_REVIEWED,
    NULLIF(TRIM(REVIEW_DECISION), '')                               AS REVIEW_DECISION,
    UMPIRES_CALL,

    -- ── Match-level context (denormalized on every row) ──────────────────────
    NULLIF(RUNS_TARGET, 0)                                          AS RUNS_TARGET,
    NULLIF(TRIM(UMPIRE), '')                                        AS UMPIRE,
    NULLIF(TRIM(PLAYER_OF_MATCH), '')                               AS PLAYER_OF_MATCH,
    MATCH_WON_BY,
    WIN_OUTCOME,
    TOSS_WINNER,
    TOSS_DECISION,
    VENUE,
    CITY,
    GENDER,
    TEAM_TYPE,
    NULLIF(SUPEROVER_WINNER, 'NA')                                  AS SUPEROVER_WINNER,
    NULLIF(RESULT_TYPE,  'NA')                                      AS RESULT_TYPE,
    NULLIF(METHOD,       'NA')                                      AS METHOD,

    -- ── Running scorecard state at this delivery ─────────────────────────────
    TEAM_RUNS,
    TEAM_BALLS,
    TEAM_WICKET,
    BATTER_RUNS,
    BATTER_BALLS,

    -- ── Partnership info (raw JSON array string) ─────────────────────────────
    BATTING_PARTNERS,
    NULLIF(TRIM(NEW_BATTER),  '')                                   AS NEW_BATTER,
    NULLIF(TRIM(NEXT_BATTER), '')                                   AS NEXT_BATTER,

    -- ── Metadata ────────────────────────────────────────────────────────────
    CURRENT_TIMESTAMP()                                             AS _LOAD_TIMESTAMP

FROM IPL.RAW.IPL_RAW;


-- -----------------------------------------------------------------------------
-- Quick row-count sanity check
-- -----------------------------------------------------------------------------
SELECT COUNT(*) AS TOTAL_DELIVERIES FROM STG.STG_DELIVERIES;
