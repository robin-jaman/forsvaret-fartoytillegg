-- ============================================================================
-- VOLUMBEREGNING: Pensjonering ved særaldersgrense
-- Politi, Forsvaret og Kriminalomsorgen
--
-- Kilder:
--   BT_STILLINGSFORHOLDSHISTORIKK_LINJER: aktive medlemmer
--   FKT_OPPTJENING_STILLING_PERIODISERT_MND: tjenestetid, AG-historikk, 10-av-15
--   FKT_OPPTJENING_MEDLEM: HAR_HATT_NEDGANG_FLG
--
-- Gjeldende AG-logikk:
--   Høy→lav: lav AG gjelder etter 3 år, ellers høyere
--   Lav→høy: høy AG gjelder umiddelbart
--
-- TPO: Aktiv i særalder i dag + minst 6 mnd særalder-historikk
-- TPE: 10-av-15-år + fødselsår vs gjeldende AG
-- SPA: 10-av-15-år, født ≥1963
-- NOTP: Født ≥1963, uttak fra 62 år (slår sammen påslagspensjon og oppsatt bruttopensjon)
--
-- Output: én rad per person. Ved samme tertial/uttaksdato for flere
-- pensjonstyper velges NOTP dersom det er en av de like typene.
-- Filter for denne cellen: AG 60 + født 1970-1972, AG 63 + født 1967, AG 65 + født 1965.
--
-- Aktiv før 01.10.2026: stillingen må ha startet før 2026-10-01, slutte 2026-10-01 eller senere
-- (eller være åpen), og siste linje i stillingshistorikken før 2026-10-01 må ikke ha AKSJON_KD 031.
-- Forfalte uttak (uttaksdato før 2026-10-01) plasseres i tertialet som inneholder 2026-10-01.
-- uttak_forfalt_flg = 1 markerer disse.
--
-- Output inneholder bare personer uten gyldig pensjon (DIM_PENSJON) per 2026-10-01.
-- Pensjon som starter 2026-10-01 teller ikke som gyldig (GYLDIG_FRA_DT < 2026-10-01).
-- Etterlattepensjon og Uførepensjon teller ikke som pensjon, så personer som kun har
-- ett av eller begge disse produktene tas med.
-- Pensjonskolonnene (1-3) viser pensjon som er gyldig i dag.
-- ============================================================================

WITH -- Siste ikke-slettede linje i stillingshistorikken før 2026-10-01 per stillingsforhold
stilling_1okt AS (
    SELECT
        STILLINGSFORHOLD_ID_KILDE,
        AKSJON_KD AS aksjon_kd_1okt
    FROM PROD.FELLES_RAPPORTERING.BT_STILLINGSFORHOLDSHISTORIKK_LINJER
    WHERE STILLING_SLETTET_I_KILDE_FLG = 0
      AND AKSJON_DT < DATE '2026-10-01'
    QUALIFY ROW_NUMBER() OVER (
        PARTITION BY STILLINGSFORHOLD_ID_KILDE
        ORDER BY AKSJON_DT DESC, NESTE_AKSJON_DT DESC NULLS FIRST
    ) = 1
),

-- Steg 1: Aktive medlemmer fra BT
alle_stillingsforhold AS (
    SELECT
        STFH.SPK_PERSON_ID_KILDE,
        STFH.PK_DIM_PERSON,
        STFH.STILLINGSFORHOLD_ID_KILDE,
        STFH.ALDERSGRENSE,
        STFH.AVTALE_NR,
        STFH.SPK_ARBEIDSGIVER_ID_KILDE,
        STFH.START_STILLINGSFORHOLD_FOM_DT,
        STFH.SLUTT_STILLINGSFORHOLD_TOM_DT,
        STFH.AKSJON_DT,
        STFH.AKSJON_KD,
        STFH.LOENN_BEL,
        STFH.LOENNSTRINN,
        STFH.FASTE_TILLEGG_BEL,
        STFH.FUNKSJON_TILLEGG_BEL,
        STFH.VARIABLE_TILLEGG_BEL,
        IFF(STFH.VARIABLE_TILLEGG_BEL > 0, 1, 0) AS variable_tillegg_flg,
        STFH.REGULATIV_KD,
        STFH.STILLING_KD,
        STFH.STILLINGSBETEGNELSE,
        STFH.STILLINGSSTOERRELSE_PRS,
        STFH.MIDLERTIDIG_STILLING_FLG,
        STFH.ER_TIMELOENNET_FLG,
        STFH.FUNGERING_FLG,
        STFH.PERMISJON_KD AS permisjon,
        STFH.SAKSBEHANDLER AS saksbehandler,
        STFH.STILLING_SLETTET_I_KILDE_FLG AS stilling_slettet_i_kilde,
        STFH.FORRIGE_AKSJON_DT,
        STFH.NESTE_AKSJON_DT,
        STFH.OMFATTET_AV_NOTP_FLG,
        STFH.FOEDT_DT,
        STFH.FOEDT_AAR,
        MONTH(STFH.FOEDT_DT) AS foedt_maaned,
        STFH.DOED_FLG AS er_doed_flg,
        STFH.ARBEIDSGIVERNAVN AS arbeidsgiver_nvn,
        OPPT.HAR_HATT_NEDGANG_FLG,
        COALESCE(OPPT.TJENESTETID_UTEN_BEGRENSNING_AAR, 0) AS tjenestetid_aar,
        COALESCE(OPPT.TJENESTETID_UTEN_BEGRENSNING_MND, 0) AS tjenestetid_mnd,
        COALESCE(OPPT.TJENESTETID_UTEN_BEGRENSNING_AAR, 0) * 12
            + COALESCE(OPPT.TJENESTETID_UTEN_BEGRENSNING_MND, 0) AS tjenestetid_total_mnd,
        IFF(STFH.ALDERSGRENSE IN (60, 63, 65), 1, 0) AS aktiv_i_saeralder
    FROM PROD.FELLES_RAPPORTERING.BT_STILLINGSFORHOLDSHISTORIKK_LINJER STFH
    LEFT JOIN PROD.OPPTJENING_INNSIKT.FKT_OPPTJENING_MEDLEM OPPT
        ON STFH.SPK_PERSON_ID_KILDE = OPPT.SPK_PERSON_ID_KILDE
        AND OPPT.TEKNISK_SISTE_VERSJON_FLG = 1
    LEFT JOIN stilling_1okt S1
        ON STFH.STILLINGSFORHOLD_ID_KILDE = S1.STILLINGSFORHOLD_ID_KILDE
    WHERE (
            (STFH.ALDERSGRENSE = 60 AND STFH.FOEDT_AAR BETWEEN 1970 AND 1972)
            OR (STFH.ALDERSGRENSE = 63 AND STFH.FOEDT_AAR = 1967)
            OR (STFH.ALDERSGRENSE = 65 AND STFH.FOEDT_AAR = 1965)
          )
      AND STFH.STILLING_SLETTET_I_KILDE_FLG = 0
      AND STFH.ER_SISTE_LINJE_I_STILLINGSFORHOLDET_FLG = 1
      AND (STFH.SLUTT_STILLINGSFORHOLD_TOM_DT > CURRENT_DATE()
           OR STFH.SLUTT_STILLINGSFORHOLD_TOM_DT IS NULL)
      AND STFH.AVTALE_NR IN (254604, 204446)
      AND STFH.START_STILLINGSFORHOLD_FOM_DT < DATE '2026-10-01'
      AND (STFH.SLUTT_STILLINGSFORHOLD_TOM_DT >= DATE '2026-10-01'
           OR STFH.SLUTT_STILLINGSFORHOLD_TOM_DT IS NULL)
      AND COALESCE(TRY_TO_NUMBER(TO_VARCHAR(S1.aksjon_kd_1okt)), 0) <> 31
),

-- Steg 2: Én rad per person (nyeste stilling)
per_person AS (
    SELECT *
    FROM alle_stillingsforhold
    QUALIFY ROW_NUMBER() OVER (
        PARTITION BY SPK_PERSON_ID_KILDE
        ORDER BY START_STILLINGSFORHOLD_FOM_DT DESC, STILLINGSFORHOLD_ID_KILDE DESC
    ) = 1
),

-- Steg 3: Særalder-historikk fra periodisert (laveste AG per person per mnd)
saeralder_per_mnd AS (
    SELECT SPK_PERSON_ID_KILDE, PK_DIM_TID_MND,
           MIN(ALDERSGRENSE) AS laveste_ag
    FROM PROD.OPPTJENING_INNSIKT.FKT_OPPTJENING_STILLING_PERIODISERT_MND
    WHERE TEKNISK_SISTE_VERSJON_FLG = 1
      AND HAR_SAERALDERSGRENSE_FLG = 1
      AND ALDERSGRENSE IN (60, 63, 65)
    GROUP BY SPK_PERSON_ID_KILDE, PK_DIM_TID_MND
),

-- Steg 4: Finn AG-overganger
med_ag_endring AS (
    SELECT *,
        IFF(laveste_ag != LAG(laveste_ag) OVER (
            PARTITION BY SPK_PERSON_ID_KILDE ORDER BY PK_DIM_TID_MND
        ), 1, 0) AS ag_endret
    FROM saeralder_per_mnd
),

med_ag_periode AS (
    SELECT *,
        SUM(ag_endret) OVER (
            PARTITION BY SPK_PERSON_ID_KILDE ORDER BY PK_DIM_TID_MND
            ROWS UNBOUNDED PRECEDING
        ) AS ag_periode_id
    FROM med_ag_endring
),

-- Steg 5: Oppsummering per person
saeralder_oppsummert AS (
    SELECT
        SPK_PERSON_ID_KILDE,
        MAX_BY(laveste_ag, PK_DIM_TID_MND) AS siste_saeralder_ag,
        MAX_BY(ag_periode_id, PK_DIM_TID_MND) AS siste_periode_id,
        COUNT(DISTINCT PK_DIM_TID_MND) AS saeralder_mnd_totalt,
        MAX(PK_DIM_TID_MND) AS siste_saeralder_mnd
    FROM med_ag_periode
    GROUP BY SPK_PERSON_ID_KILDE
),

siste_ag_varighet AS (
    SELECT p.SPK_PERSON_ID_KILDE,
           COUNT(DISTINCT p.PK_DIM_TID_MND) AS mnd_i_siste_ag
    FROM med_ag_periode p
    JOIN saeralder_oppsummert o
        ON p.SPK_PERSON_ID_KILDE = o.SPK_PERSON_ID_KILDE
        AND p.ag_periode_id = o.siste_periode_id
    GROUP BY p.SPK_PERSON_ID_KILDE
),

forrige_ag_cte AS (
    SELECT DISTINCT p.SPK_PERSON_ID_KILDE,
           FIRST_VALUE(p.laveste_ag) OVER (
               PARTITION BY p.SPK_PERSON_ID_KILDE ORDER BY p.PK_DIM_TID_MND DESC
           ) AS forrige_ag
    FROM med_ag_periode p
    JOIN saeralder_oppsummert o
        ON p.SPK_PERSON_ID_KILDE = o.SPK_PERSON_ID_KILDE
        AND p.ag_periode_id = o.siste_periode_id - 1
),

-- Steg 6: Gjeldende AG med 3-årsregel
gjeldende_ag_beregnet AS (
    SELECT
        o.SPK_PERSON_ID_KILDE,
        o.siste_saeralder_ag,
        o.saeralder_mnd_totalt,
        o.siste_saeralder_mnd,
        v.mnd_i_siste_ag,
        f.forrige_ag,
        CASE
            WHEN f.forrige_ag IS NOT NULL
                AND o.siste_saeralder_ag < f.forrige_ag
                AND v.mnd_i_siste_ag < 36
            THEN f.forrige_ag
            ELSE o.siste_saeralder_ag
        END AS gjeldende_ag
    FROM saeralder_oppsummert o
    LEFT JOIN siste_ag_varighet v ON o.SPK_PERSON_ID_KILDE = v.SPK_PERSON_ID_KILDE
    LEFT JOIN forrige_ag_cte f ON o.SPK_PERSON_ID_KILDE = f.SPK_PERSON_ID_KILDE
),

-- Steg 7: 10-av-15-år beregning
saeralder_10av15 AS (
    SELECT
        pp.SPK_PERSON_ID_KILDE,
        COUNT(DISTINCT s.PK_DIM_TID_MND) AS saeralder_mnd_15aar,
        ROUND(COUNT(DISTINCT s.PK_DIM_TID_MND) / 12.0, 1) AS saeralder_aar_15aar
    FROM per_person pp
    LEFT JOIN gjeldende_ag_beregnet g ON pp.SPK_PERSON_ID_KILDE = g.SPK_PERSON_ID_KILDE
    LEFT JOIN saeralder_per_mnd s
        ON pp.SPK_PERSON_ID_KILDE = s.SPK_PERSON_ID_KILDE
        AND s.PK_DIM_TID_MND >= (pp.FOEDT_AAR + COALESCE(g.gjeldende_ag, pp.ALDERSGRENSE) - 15) * 100 + pp.foedt_maaned
        AND s.PK_DIM_TID_MND <= (pp.FOEDT_AAR + COALESCE(g.gjeldende_ag, pp.ALDERSGRENSE)) * 100 + pp.foedt_maaned
    GROUP BY pp.SPK_PERSON_ID_KILDE
),

-- Steg 8: Har tjenestetid før 2020 (for oppsatt bruttopensjon)
tjenestetid_foer_2020 AS (
    SELECT DISTINCT SPK_PERSON_ID_KILDE
    FROM PROD.OPPTJENING_INNSIKT.FKT_OPPTJENING_STILLING_PERIODISERT_MND
    WHERE TEKNISK_SISTE_VERSJON_FLG = 1
      AND PK_DIM_TID_MND < 202001
),

-- Steg 9: Beregn uttaksdatoer og rettigheter
med_uttak AS (
    SELECT
        pp.*,
        g.gjeldende_ag,
        g.saeralder_mnd_totalt,
        g.siste_saeralder_mnd,
        g.mnd_i_siste_ag,
        t15.saeralder_mnd_15aar,
        t15.saeralder_aar_15aar,
        IFF(tf.SPK_PERSON_ID_KILDE IS NOT NULL, 1, 0) AS har_tjenestetid_foer_2020,
        DATEDIFF('month', pp.FOEDT_DT, CURRENT_DATE()) AS alder_mnd_naa,
        DATEADD('month', 1, DATE_FROM_PARTS(
            pp.FOEDT_AAR + COALESCE(g.gjeldende_ag, pp.ALDERSGRENSE),
            pp.foedt_maaned, 1)) AS uttak_dato_aldersgrense,
        DATEADD('month', 1, DATE_FROM_PARTS(
            pp.FOEDT_AAR + COALESCE(g.gjeldende_ag, pp.ALDERSGRENSE) - 3,
            pp.foedt_maaned, 1)) AS uttak_dato_tidligst_85,
        DATEADD('month', 1, DATE_FROM_PARTS(pp.FOEDT_AAR + 62, pp.foedt_maaned, 1)) AS uttak_dato_spa,

        -- TPO: Aktiv i særalder i dag + minst 6 mnd særalder-historikk
        CASE WHEN pp.aktiv_i_saeralder = 1
             AND COALESCE(g.saeralder_mnd_totalt, 0) >= 6
             AND (
                 (pp.FOEDT_AAR BETWEEN 1963 AND 1964 AND COALESCE(g.gjeldende_ag, 99) = 65)
                 OR (pp.FOEDT_AAR BETWEEN 1963 AND 1966 AND COALESCE(g.gjeldende_ag, 99) = 63)
                 OR (pp.FOEDT_AAR BETWEEN 1963 AND 1969 AND COALESCE(g.gjeldende_ag, 99) = 60)
             )
        THEN 1 ELSE 0 END AS har_rett_TPO,

        -- TPE: Fødselsår vs gjeldende AG + 10-av-15
        CASE
            WHEN pp.FOEDT_AAR >= 1970 AND COALESCE(g.gjeldende_ag, 99) = 60 THEN 1
            WHEN pp.FOEDT_AAR >= 1967 AND COALESCE(g.gjeldende_ag, 99) = 63 THEN 1
            ELSE 0
        END AS har_rett_TPE,

        -- SPA: Født 1963+, har hatt særalder
        CASE WHEN pp.FOEDT_AAR >= 1963
             AND COALESCE(g.gjeldende_ag, 99) IN (60, 63, 65)
        THEN 1 ELSE 0 END AS har_rett_SPA,

        -- 10-av-15
        IFF(COALESCE(t15.saeralder_aar_15aar, 0) >= 10.0, 1, 0) AS oppfyller_10_av_15_aar,

        -- 85-regel
        CASE
            WHEN COALESCE(g.gjeldende_ag, 99) = 60 AND pp.FOEDT_AAR <= 1972 THEN 1
            WHEN COALESCE(g.gjeldende_ag, 99) = 63 AND pp.FOEDT_AAR <= 1969 THEN 1
            WHEN COALESCE(g.gjeldende_ag, 99) = 65 AND pp.FOEDT_AAR <= 1964 THEN 1
            ELSE 0
        END AS kan_bruke_85regel
    FROM per_person pp
    LEFT JOIN gjeldende_ag_beregnet g ON pp.SPK_PERSON_ID_KILDE = g.SPK_PERSON_ID_KILDE
    LEFT JOIN saeralder_10av15 t15 ON pp.SPK_PERSON_ID_KILDE = t15.SPK_PERSON_ID_KILDE
    LEFT JOIN tjenestetid_foer_2020 tf ON pp.SPK_PERSON_ID_KILDE = tf.SPK_PERSON_ID_KILDE
),

-- Steg 10: 85-regel beregning
med_85regel_sjekk AS (
    SELECT
        *,
        (alder_mnd_naa + tjenestetid_total_mnd) AS sum_85_mnd_idag,
        GREATEST(0, CEIL((1020.0 - (alder_mnd_naa + tjenestetid_total_mnd)) / 2.0)) AS mnd_til_85regel,
        CASE
            WHEN kan_bruke_85regel = 0 THEN NULL
            WHEN DATEADD('month',
                    GREATEST(0, CEIL((1020.0 - (alder_mnd_naa + tjenestetid_total_mnd)) / 2.0)),
                    CURRENT_DATE()
                 ) > uttak_dato_aldersgrense THEN NULL
            ELSE GREATEST(
                uttak_dato_tidligst_85,
                DATEADD('month',
                    GREATEST(0, CEIL((1020.0 - (alder_mnd_naa + tjenestetid_total_mnd)) / 2.0)),
                    CURRENT_DATE()
                )
            )
        END AS uttak_dato_85regel,
        IFF(
            kan_bruke_85regel = 1
            AND DATEADD('month',
                    GREATEST(0, CEIL((1020.0 - (alder_mnd_naa + tjenestetid_total_mnd)) / 2.0)),
                    CURRENT_DATE()
                ) <= uttak_dato_aldersgrense,
            1, 0
        ) AS oppfyller_85regel
    FROM med_uttak
),

-- Steg 11: Generer rader per pensjonstype
med_pensjonstype AS (
    SELECT *, 'Tidligpensjon på overgangsregler' AS pensjonstype,
        COALESCE(uttak_dato_85regel, uttak_dato_aldersgrense) AS uttak_dato
    FROM med_85regel_sjekk WHERE har_rett_TPO = 1
    UNION ALL
    SELECT *, 'Tidligpensjon' AS pensjonstype,
        COALESCE(uttak_dato_85regel, uttak_dato_aldersgrense) AS uttak_dato
    FROM med_85regel_sjekk WHERE har_rett_TPE = 1 AND oppfyller_10_av_15_aar = 1
    UNION ALL
    SELECT *, 'Særalderspåslag' AS pensjonstype, uttak_dato_spa AS uttak_dato
    FROM med_85regel_sjekk WHERE har_rett_SPA = 1 AND oppfyller_10_av_15_aar = 1
    UNION ALL
    SELECT *, 'NOTP' AS pensjonstype, uttak_dato_spa AS uttak_dato
    FROM med_85regel_sjekk WHERE FOEDT_AAR >= 1963
),

-- Steg 12: Én rad per person per pensjonstype (tidligst uttak)
med_pensjonstype_dedup AS (
    SELECT *
    FROM med_pensjonstype
    QUALIFY ROW_NUMBER() OVER (
        PARTITION BY SPK_PERSON_ID_KILDE, pensjonstype
        ORDER BY uttak_dato ASC
    ) = 1
),

-- Steg 13: Slå på tertial for hver (person, pensjonstype)-rad.
-- Forfalte uttak (før 2026-10-01) plasseres i tertialet som inneholder 2026-10-01.
med_pensjonstype_med_tertial AS (
    SELECT
        p.*,
        IFF(p.uttak_dato < DATE '2026-10-01', 1, 0) AS uttak_forfalt_flg,
        t.AAR_TERTIAL AS tertial,
        t.AAR,
        t.AAR_MAANED,
        t.AAR_KVARTAL
    FROM med_pensjonstype_dedup p
    LEFT JOIN PROD.FELLES_INNSIKT.DIM_TID t
        ON t.DATO = GREATEST(p.uttak_dato, DATE '2026-10-01')
),

-- Steg 14: Én rad per person totalt. Velger tidligste tertial/uttaksdato.
-- Ved likt tertial mellom flere pensjonstyper velges NOTP dersom det er
-- en av de like typene, ellers tidligste eksakte uttaksdato.
med_person_unik AS (
    SELECT *
    FROM med_pensjonstype_med_tertial
    QUALIFY ROW_NUMBER() OVER (
        PARTITION BY SPK_PERSON_ID_KILDE
        ORDER BY
            tertial ASC,
            IFF(pensjonstype = 'NOTP', 0, 1) ASC,
            uttak_dato ASC
    ) = 1
),

fremtidige_tertialer AS (
    SELECT DISTINCT AAR_TERTIAL
    FROM PROD.FELLES_INNSIKT.DIM_TID
    WHERE AAR_TERTIAL >= (
        SELECT AAR_TERTIAL FROM PROD.FELLES_INNSIKT.DIM_TID WHERE DATO = CURRENT_DATE()
    )
    ORDER BY AAR_TERTIAL
    LIMIT 4
),

-- Steg 15: Personer med gyldig pensjon per 2026-10-01
-- (Etterlattepensjon og Uførepensjon teller ikke)
pensjon_per_1okt AS (
    SELECT DISTINCT pe.PK_DIM_PERSON
    FROM PROD.FELLES_INNSIKT.DIM_PENSJON pe
    WHERE pe.TEKNISK_SISTE_VERSJON_FLG = 1
      AND pe.ANNULLERT_FLG = 0
      AND pe.GYLDIG_FRA_DT < DATE '2026-10-01'
      AND (pe.GYLDIG_TIL_DT > DATE '2026-10-01' OR pe.GYLDIG_TIL_DT IS NULL)
      AND COALESCE(pe.PENSJONSPRODUKT, '') NOT IN ('Etterlattepensjon', 'Uførepensjon')
),

-- Steg 16: Ranger personens pensjonsprodukter som er gyldige i dag (nyeste GYLDIG_FRA_DT først),
-- slik at vi kan slå dem ut i egne kolonner (pensjon 1, 2, 3) uten å duplisere rader.
pensjon_rangert AS (
    SELECT
        pe.PK_DIM_PERSON,
        pe.PENSJONSTYPE_KD,
        pe.PENSJONSPRODUKT,
        ROW_NUMBER() OVER (
            PARTITION BY pe.PK_DIM_PERSON
            ORDER BY pe.GYLDIG_FRA_DT DESC, pe.PK_DIM_PENSJON DESC
        ) AS rn
    FROM PROD.FELLES_INNSIKT.DIM_PENSJON pe
    WHERE pe.TEKNISK_SISTE_VERSJON_FLG = 1
    AND (pe.gyldig_til_dt > CURRENT_DATE()
        OR pe.gyldig_til_dt IS NULL) AND pe.ANNULLERT_FLG = 0
)

SELECT
    p.SPK_PERSON_ID_KILDE,
    dp.FOEDSEL_NR,
    p.PK_DIM_PERSON,
    dp.FORNAVN,
    dp.ETTERNAVN,
    p.uttak_forfalt_flg,
    pe1.PENSJONSTYPE_KD AS pensjonstype_kd_1,
    pe1.PENSJONSPRODUKT AS pensjonsprodukt_1,
    pe2.PENSJONSTYPE_KD AS pensjonstype_kd_2,
    pe2.PENSJONSPRODUKT AS pensjonsprodukt_2,
    pe3.PENSJONSTYPE_KD AS pensjonstype_kd_3,
    pe3.PENSJONSPRODUKT AS pensjonsprodukt_3
FROM med_person_unik p
LEFT JOIN PROD.PERSON_INNSIKT.DIM_PERSON dp
    ON p.SPK_PERSON_ID_KILDE = dp.SPK_PERSON_ID
LEFT JOIN pensjon_rangert pe1
    ON p.PK_DIM_PERSON = pe1.PK_DIM_PERSON AND pe1.rn = 1
LEFT JOIN pensjon_rangert pe2
    ON p.PK_DIM_PERSON = pe2.PK_DIM_PERSON AND pe2.rn = 2
LEFT JOIN pensjon_rangert pe3
    ON p.PK_DIM_PERSON = pe3.PK_DIM_PERSON AND pe3.rn = 3
WHERE p.tertial IN (SELECT AAR_TERTIAL FROM fremtidige_tertialer)
  AND NOT EXISTS (
      SELECT 1 FROM pensjon_per_1okt pn WHERE pn.PK_DIM_PERSON = p.PK_DIM_PERSON
  )
ORDER BY p.pensjonstype, p.tertial, p.FOEDT_AAR, p.SPK_PERSON_ID_KILDE