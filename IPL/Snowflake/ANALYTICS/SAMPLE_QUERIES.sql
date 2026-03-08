-- =============================================================================
-- IPL ANALYTICS  ─  SAMPLE QUERIES
-- Database : IPL
-- =============================================================================

USE DATABASE IPL;


-- ─────────────────────────────────────────────────────────────────────────────
-- 1. BATTER PERFORMANCE  ─  Career summary (all seasons)
-- ─────────────────────────────────────────────────────────────────────────────
SELECT
    p.PLAYER_NAME,
    COUNT(DISTINCT f.MATCH_ID)                                          AS MATCHES,
    SUM(f.RUNS_BATTER)                                                  AS TOTAL_RUNS,
    SUM(f.VALID_BALL::INT)                                              AS BALLS_FACED,
    COUNT(CASE WHEN f.IS_WICKET AND f.STRIKER_OUT THEN 1 END)           AS DISMISSALS,
    ROUND(SUM(f.RUNS_BATTER) / NULLIF(COUNT(CASE WHEN f.IS_WICKET AND f.STRIKER_OUT THEN 1 END), 0), 2)
                                                                        AS BATTING_AVG,
    ROUND(SUM(f.RUNS_BATTER) * 100.0 / NULLIF(SUM(f.VALID_BALL::INT), 0), 2)
                                                                        AS STRIKE_RATE,
    SUM(f.IS_BOUNDARY_4::INT)                                           AS FOURS,
    SUM(f.IS_BOUNDARY_6::INT)                                           AS SIXES,
    MAX(f.BATTER_RUNS)                                                  AS HIGHEST_SCORE
FROM FACT.FACT_DELIVERY         f
JOIN DIM.DIM_PLAYER             p   ON p.PLAYER_SK = f.BATTER_PLAYER_SK
GROUP BY p.PLAYER_NAME
HAVING SUM(f.RUNS_BATTER) > 500
ORDER BY TOTAL_RUNS DESC
LIMIT 20;


-- ─────────────────────────────────────────────────────────────────────────────
-- 2. BATTER PERFORMANCE  ─  Season-by-season for a specific player
-- ─────────────────────────────────────────────────────────────────────────────
SELECT
    s.SEASON_LABEL,
    p.TEAM_NAME,
    COUNT(DISTINCT f.MATCH_ID)                                          AS MATCHES,
    SUM(f.RUNS_BATTER)                                                  AS RUNS,
    SUM(f.VALID_BALL::INT)                                              AS BALLS,
    ROUND(SUM(f.RUNS_BATTER) * 100.0 / NULLIF(SUM(f.VALID_BALL::INT), 0), 2)
                                                                        AS STRIKE_RATE,
    SUM(f.IS_BOUNDARY_4::INT)                                           AS FOURS,
    SUM(f.IS_BOUNDARY_6::INT)                                           AS SIXES
FROM FACT.FACT_DELIVERY         f
JOIN DIM.DIM_PLAYER             p   ON p.PLAYER_SK  = f.BATTER_PLAYER_SK
JOIN DIM.DIM_SEASON             s   ON s.SEASON_SK  = f.SEASON_SK
WHERE p.PLAYER_NAME = 'V Kohli'     -- ← change player name
GROUP BY s.SEASON_LABEL, s.SEASON, p.TEAM_NAME
ORDER BY s.SEASON;


-- ─────────────────────────────────────────────────────────────────────────────
-- 3. BOWLER PERFORMANCE  ─  Career summary
-- ─────────────────────────────────────────────────────────────────────────────
SELECT
    p.PLAYER_NAME,
    COUNT(DISTINCT f.MATCH_ID)                                          AS MATCHES,
    SUM(f.VALID_BALL::INT)                                              AS BALLS_BOWLED,
    ROUND(SUM(f.VALID_BALL::INT) / 6.0, 1)                             AS OVERS,
    SUM(f.RUNS_BOWLER)                                                  AS RUNS_CONCEDED,
    SUM(f.BOWLER_WICKET::INT)                                           AS WICKETS,
    ROUND(SUM(f.RUNS_BOWLER) * 6.0 / NULLIF(SUM(f.VALID_BALL::INT), 0), 2)
                                                                        AS ECONOMY,
    ROUND(SUM(f.RUNS_BOWLER) / NULLIF(SUM(f.BOWLER_WICKET::INT), 0), 2)
                                                                        AS BOWLING_AVG,
    ROUND(SUM(f.VALID_BALL::INT) / NULLIF(SUM(f.BOWLER_WICKET::INT), 0), 2)
                                                                        AS STRIKE_RATE,
    SUM(CASE WHEN RUNS_TOTAL = 0 AND VALID_BALL THEN 1 ELSE 0 END)     AS DOT_BALLS
FROM FACT.FACT_DELIVERY         f
JOIN DIM.DIM_PLAYER             p   ON p.PLAYER_SK = f.BOWLER_PLAYER_SK
GROUP BY p.PLAYER_NAME
HAVING SUM(f.BOWLER_WICKET::INT) >= 20
ORDER BY WICKETS DESC
LIMIT 20;


-- ─────────────────────────────────────────────────────────────────────────────
-- 4. TEAM WIN / LOSS  ─  Season-by-season win rates
-- ─────────────────────────────────────────────────────────────────────────────
WITH match_results AS (
    SELECT
        s.SEASON_LABEL,
        m.MATCH_WON_BY,
        CASE WHEN m.BATTING_FIRST_TEAM  = m.MATCH_WON_BY THEN m.BATTING_FIRST_TEAM
             WHEN m.BATTING_SECOND_TEAM = m.MATCH_WON_BY THEN m.BATTING_SECOND_TEAM
        END                                                             AS WINNER,
        m.BATTING_FIRST_TEAM,
        m.BATTING_SECOND_TEAM
    FROM DIM.DIM_MATCH          m
    JOIN DIM.DIM_SEASON         s ON s.SEASON_SK = m.SEASON_SK
    WHERE m.RESULT_TYPE IS NULL     -- exclude no-result / tie edge cases
),
team_season AS (
    SELECT SEASON_LABEL, BATTING_FIRST_TEAM AS TEAM_NAME, WINNER FROM match_results
    UNION ALL
    SELECT SEASON_LABEL, BATTING_SECOND_TEAM, WINNER FROM match_results
)
SELECT
    SEASON_LABEL,
    TEAM_NAME,
    COUNT(*)                                                            AS MATCHES_PLAYED,
    SUM(CASE WHEN TEAM_NAME = WINNER THEN 1 ELSE 0 END)                AS WINS,
    COUNT(*) - SUM(CASE WHEN TEAM_NAME = WINNER THEN 1 ELSE 0 END)     AS LOSSES,
    ROUND(SUM(CASE WHEN TEAM_NAME = WINNER THEN 1 ELSE 0 END) * 100.0 / COUNT(*), 1)
                                                                        AS WIN_PCT
FROM team_season
GROUP BY SEASON_LABEL, TEAM_NAME
ORDER BY SEASON_LABEL, WINS DESC;


-- ─────────────────────────────────────────────────────────────────────────────
-- 5. TOSS IMPACT  ─  Does winning the toss help?
-- ─────────────────────────────────────────────────────────────────────────────
SELECT
    TOSS_DECISION,
    COUNT(*)                                                            AS TOTAL_MATCHES,
    SUM(CASE WHEN TOSS_WINNER = MATCH_WON_BY THEN 1 ELSE 0 END)        AS TOSS_WINNER_WON,
    ROUND(
        SUM(CASE WHEN TOSS_WINNER = MATCH_WON_BY THEN 1 ELSE 0 END)
        * 100.0 / COUNT(*), 1
    )                                                                   AS TOSS_WIN_PCT
FROM DIM.DIM_MATCH
WHERE RESULT_TYPE IS NULL
GROUP BY TOSS_DECISION
ORDER BY TOSS_DECISION;


-- ─────────────────────────────────────────────────────────────────────────────
-- 6. VENUE ANALYSIS  ─  Average first-innings score & win rate by venue
-- ─────────────────────────────────────────────────────────────────────────────
WITH innings_totals AS (
    SELECT
        f.MATCH_ID,
        f.INNINGS,
        v.VENUE_NAME,
        v.CITY,
        m.MATCH_WON_BY,
        m.BATTING_FIRST_TEAM,
        SUM(f.RUNS_TOTAL)                                               AS INNINGS_RUNS,
        SUM(f.IS_WICKET::INT)                                           AS WICKETS_FALLEN
    FROM FACT.FACT_DELIVERY     f
    JOIN DIM.DIM_VENUE          v   ON v.VENUE_SK  = f.VENUE_SK
    JOIN DIM.DIM_MATCH          m   ON m.MATCH_SK  = f.MATCH_SK
    GROUP BY f.MATCH_ID, f.INNINGS, v.VENUE_NAME, v.CITY,
             m.MATCH_WON_BY, m.BATTING_FIRST_TEAM
)
SELECT
    VENUE_NAME,
    CITY,
    COUNT(DISTINCT MATCH_ID)                                            AS MATCHES,
    ROUND(AVG(CASE WHEN INNINGS = 1 THEN INNINGS_RUNS END), 0)          AS AVG_1ST_INN_SCORE,
    ROUND(AVG(CASE WHEN INNINGS = 2 THEN INNINGS_RUNS END), 0)          AS AVG_2ND_INN_SCORE,
    SUM(CASE WHEN INNINGS = 1 AND BATTING_FIRST_TEAM = MATCH_WON_BY
             THEN 1 ELSE 0 END)                                         AS BATTING_FIRST_WINS,
    COUNT(DISTINCT CASE WHEN INNINGS = 1 THEN MATCH_ID END)             AS TOTAL_MATCHES_AT_VENUE,
    ROUND(
        SUM(CASE WHEN INNINGS = 1 AND BATTING_FIRST_TEAM = MATCH_WON_BY THEN 1 ELSE 0 END)
        * 100.0 / NULLIF(COUNT(DISTINCT CASE WHEN INNINGS = 1 THEN MATCH_ID END), 0), 1
    )                                                                   AS BATTING_FIRST_WIN_PCT
FROM innings_totals
GROUP BY VENUE_NAME, CITY
HAVING COUNT(DISTINCT MATCH_ID) >= 5
ORDER BY MATCHES DESC;


-- ─────────────────────────────────────────────────────────────────────────────
-- 7. SEASON TRENDS  ─  Avg runs per over across seasons (scoring rate)
-- ─────────────────────────────────────────────────────────────────────────────
SELECT
    s.SEASON_LABEL,
    COUNT(DISTINCT f.MATCH_ID)                                          AS MATCHES,
    SUM(f.RUNS_TOTAL)                                                   AS TOTAL_RUNS,
    SUM(f.VALID_BALL::INT)                                              AS TOTAL_BALLS,
    ROUND(SUM(f.RUNS_TOTAL) * 6.0 / NULLIF(SUM(f.VALID_BALL::INT), 0), 2)
                                                                        AS RUN_RATE,
    ROUND(SUM(f.IS_WICKET::INT) * 1.0 / NULLIF(COUNT(DISTINCT f.MATCH_ID), 0), 2)
                                                                        AS AVG_WICKETS_PER_MATCH,
    SUM(f.IS_BOUNDARY_4::INT)                                           AS TOTAL_FOURS,
    SUM(f.IS_BOUNDARY_6::INT)                                           AS TOTAL_SIXES
FROM FACT.FACT_DELIVERY         f
JOIN DIM.DIM_SEASON             s ON s.SEASON_SK = f.SEASON_SK
WHERE f.INNINGS IN (1, 2)
GROUP BY s.SEASON_LABEL, s.SEASON
ORDER BY s.SEASON;


-- ─────────────────────────────────────────────────────────────────────────────
-- 8. PLAYER OF THE MATCH  ─  Most frequent winners
-- ─────────────────────────────────────────────────────────────────────────────
SELECT
    PLAYER_OF_MATCH,
    COUNT(*)    AS AWARDS
FROM DIM.DIM_MATCH
WHERE PLAYER_OF_MATCH IS NOT NULL
GROUP BY PLAYER_OF_MATCH
ORDER BY AWARDS DESC
LIMIT 15;
