-- 07_check_extent.sql: read-only audit for the published 271-light data set.
-- Run as SPATIAL_USER after sql/04 has created V_LIGHTS_COAST.
-- No table/view/metadata changes. SPOOL writes only a local execution log.
-- These checks DO NOT establish completeness of the 26 meshes inside the box.
-- 5138 + 5238 outer box: longitude 138..139, latitude 34..35+1/3.
-- E/W: distance to finite meridian boundary segments, ellipsoidal=true.
-- N/S: conservative lower bound of 110000 m per latitude degree.
-- WGS84 meridional arc per degree is >= 110574 m globally; 110000 is lower.
-- REVIEW if boundary bound <= adopted coast distance + 0.10 m.
-- A REVIEW flag suggests acquiring additional data; it is not proof of error.
-- Executed on 2026-11-17 for the 271-light data set; results are shown in the article.
SET ECHO ON
SET FEEDBACK ON
SET SERVEROUTPUT ON
SET LINESIZE 240
SET PAGESIZE 1000
WHENEVER SQLERROR EXIT SQL.SQLCODE ROLLBACK
SPOOL 07_check_extent.log

SELECT USER AS LOGIN_USER,
       SYS_CONTEXT('USERENV','CURRENT_SCHEMA') AS CURRENT_SCHEMA FROM DUAL;

DECLARE
  n NUMBER;
BEGIN
  IF USER <> 'SPATIAL_USER'
     OR SYS_CONTEXT('USERENV','CURRENT_SCHEMA') <> 'SPATIAL_USER' THEN
    RAISE_APPLICATION_ERROR(-20070, 'Use the SPATIAL_USER schema.');
  END IF;
  SELECT COUNT(*) INTO n FROM V_LIGHTS_COAST;
  IF n <> 271 THEN
    RAISE_APPLICATION_ERROR(-20071, 'Expected 271 lights; review data and audit scope.');
  END IF;
  SELECT COUNT(*) - COUNT(DISTINCT ASSET_ID) INTO n FROM V_LIGHTS_COAST;
  IF n <> 0 THEN
    RAISE_APPLICATION_ERROR(-20072, 'Missing or duplicate asset IDs.');
  END IF;
  SELECT COUNT(*) INTO n
  FROM V_LIGHTS_COAST v
  WHERE v.COAST_DISTANCE_M IS NULL OR v.COAST_DISTANCE_M < 0
     OR v.GEOM IS NULL
     OR NVL(v.GEOM.SDO_GTYPE, -1) <> 2001
     OR NVL(v.GEOM.SDO_SRID, -1) <> 4326
     OR v.GEOM.SDO_POINT IS NULL
     OR v.GEOM.SDO_POINT.X IS NULL OR v.GEOM.SDO_POINT.Y IS NULL
     OR v.GEOM.SDO_POINT.X NOT BETWEEN 138 AND 139
     OR v.GEOM.SDO_POINT.Y NOT BETWEEN 34 AND (35 + 1/3);
  IF n <> 0 THEN
    RAISE_APPLICATION_ERROR(-20073, 'Missing distance, unsupported point, or point outside audit box.');
  END IF;
  SELECT COUNT(*) INTO n FROM V_LIGHTS_COAST v
  WHERE NVL(SDO_GEOM.VALIDATE_GEOMETRY_WITH_CONTEXT(v.GEOM, 0.05),'NULL') <> 'TRUE';
  IF n <> 0 THEN
    RAISE_APPLICATION_ERROR(-20074, 'Invalid point geometry.');
  END IF;
END;
/

WITH BOUNDARY AS (
  SELECT 'EAST' AS EDGE,
         SDO_GEOMETRY(2002, 4326, NULL, SDO_ELEM_INFO_ARRAY(1,2,1),
           SDO_ORDINATE_ARRAY(139,34,139,35+1/3)) AS GEOM FROM DUAL
  UNION ALL
  SELECT 'WEST',
         SDO_GEOMETRY(2002, 4326, NULL, SDO_ELEM_INFO_ARRAY(1,2,1),
           SDO_ORDINATE_ARRAY(138,34,138,35+1/3)) FROM DUAL
), CHECKS AS (
  SELECT v.ASSET_ID, v.COAST_DISTANCE_M, b.EDGE,
         SDO_GEOM.SDO_DISTANCE(v.GEOM,b.GEOM,0.05,'unit=M','true') AS EDGE_BOUND_M
  FROM V_LIGHTS_COAST v CROSS JOIN BOUNDARY b
  UNION ALL
  SELECT v.ASSET_ID, v.COAST_DISTANCE_M, 'NORTH',
         110000 * ((35+1/3) - v.GEOM.SDO_POINT.Y)
  FROM V_LIGHTS_COAST v
  UNION ALL
  SELECT v.ASSET_ID, v.COAST_DISTANCE_M, 'SOUTH',
         110000 * (v.GEOM.SDO_POINT.Y - 34)
  FROM V_LIGHTS_COAST v
)
SELECT EDGE, COUNT(*) AS LIGHTS_CHECKED,
       SUM(CASE WHEN EDGE_BOUND_M IS NULL THEN 1 ELSE 0 END) AS NULL_RESULTS,
       ROUND(MIN(EDGE_BOUND_M),3) AS MIN_EDGE_BOUND_M,
       ROUND(MIN(EDGE_BOUND_M-COAST_DISTANCE_M),3) AS MIN_MARGIN_M,
       SUM(CASE WHEN EDGE_BOUND_M IS NULL
                     OR EDGE_BOUND_M <= COAST_DISTANCE_M + 0.10
                THEN 1 ELSE 0 END) AS REVIEW_COUNT
FROM CHECKS GROUP BY EDGE ORDER BY EDGE;

WITH BOUNDARY AS (
  SELECT 'EAST' AS EDGE,
         SDO_GEOMETRY(2002, 4326, NULL, SDO_ELEM_INFO_ARRAY(1,2,1),
           SDO_ORDINATE_ARRAY(139,34,139,35+1/3)) AS GEOM FROM DUAL
  UNION ALL
  SELECT 'WEST',
         SDO_GEOMETRY(2002, 4326, NULL, SDO_ELEM_INFO_ARRAY(1,2,1),
           SDO_ORDINATE_ARRAY(138,34,138,35+1/3)) FROM DUAL
), CHECKS AS (
  SELECT v.ASSET_ID, v.COAST_DISTANCE_M, b.EDGE,
         SDO_GEOM.SDO_DISTANCE(v.GEOM,b.GEOM,0.05,'unit=M','true') AS EDGE_BOUND_M
  FROM V_LIGHTS_COAST v CROSS JOIN BOUNDARY b
  UNION ALL
  SELECT v.ASSET_ID, v.COAST_DISTANCE_M, 'NORTH',
         110000 * ((35+1/3) - v.GEOM.SDO_POINT.Y)
  FROM V_LIGHTS_COAST v
  UNION ALL
  SELECT v.ASSET_ID, v.COAST_DISTANCE_M, 'SOUTH',
         110000 * (v.GEOM.SDO_POINT.Y - 34)
  FROM V_LIGHTS_COAST v
)
SELECT ASSET_ID, EDGE, ROUND(COAST_DISTANCE_M,3) AS COAST_M,
       ROUND(EDGE_BOUND_M,3) AS EDGE_BOUND_M,
       ROUND(EDGE_BOUND_M-COAST_DISTANCE_M,3) AS MARGIN_M
FROM CHECKS
WHERE EDGE_BOUND_M IS NULL OR EDGE_BOUND_M <= COAST_DISTANCE_M + 0.10
ORDER BY EDGE, EDGE_BOUND_M NULLS FIRST, ASSET_ID;

PROMPT Four summary rows must each contain 271 checked lights and zero NULL results.
PROMPT Zero REVIEW_COUNT excludes a closer line outside this outer rectangle only.
PROMPT Completeness inside the rectangle must be checked separately against source coverage.
PROMPT For REVIEW rows, add relevant surrounding meshes and recompute; do not infer failure.
SPOOL OFF
