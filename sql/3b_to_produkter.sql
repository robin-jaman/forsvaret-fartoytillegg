with
-- Siste linje i hvert stillingsforhold slik den var per 2026-11-01 (siste linje med AKSJON_DT senest datoen), ikke siste linje i dag.
STILLING_PER_DATO as (
    select
        s.PK_DIM_PERSON,
        s.AKSJON_DT,
        s.AKSJON_KD,
        s.START_STILLINGSFORHOLD_FOM_DT,
        s.SLUTT_STILLINGSFORHOLD_TOM_DT
    from PROD.FELLES_RAPPORTERING.BT_STILLINGSFORHOLDSHISTORIKK_LINJER s
    where s.AVTALE_NR in (254604, 204446)
        and s.STILLING_SLETTET_I_KILDE_FLG = 0
        and s.AKSJON_DT <= '2026-11-01'
    qualify row_number() over (
        partition by s.PK_DIM_PERSON, s.STILLINGSFORHOLD_ID_KILDE
        order by s.AKSJON_DT desc
    ) = 1
),
-- Personer med stillingsforhold i Forsvaret som overlapper perioden 2020-01-01 til 2026-11-01 (én rad per person, ingen fan-out mot pensjonsradene)
STILLING_FORSVARET as (
    select distinct PK_DIM_PERSON
    from STILLING_PER_DATO
    where AKSJON_DT >= '2020-01-01'
        and START_STILLINGSFORHOLD_FOM_DT <= '2026-11-01'
        and (SLUTT_STILLINGSFORHOLD_TOM_DT >= '2020-01-01' or SLUTT_STILLINGSFORHOLD_TOM_DT is null)
),
BASE as (
    select
        f.PK_DIM_PERSON,
        dp.SPK_PERSON_ID,
        dp.foedsel_nr as FOEDSELSNUMMER,
        -- ETP og BAR: fødselsår gjelder avdød (NULL hvis avdød mangler eller mangler fødselsår). Ellers pensjonisten.
        case when dpa.PENSJONSPRODUKT_KD in ('ETP', 'BAR') then dav.foedt_aar else dp.foedt_aar end as foedt_aar,
        case when dpa.PENSJONSPRODUKT_KD in ('ETP', 'BAR') then f.PK_DIM_PERSON_AVDOED end as PK_DIM_PERSON_AVDOED,
        case when dpa.PENSJONSPRODUKT_KD in ('ETP', 'BAR') then dav.SPK_PERSON_ID end as SPK_PERSON_ID_AVDOED,
        case when dpa.PENSJONSPRODUKT_KD in ('ETP', 'BAR') then dav.foedsel_nr end as FOEDSELSNUMMER_AVDOED,
        dpa.PENSJONSPRODUKT_KD,
        dpr.PENSJONSPRODUKT as PENSJONSPRODUKT_BESKRIVELSE,
        dpr.produktgruppe as PENSJONSPRODUKTGRUPPE,
        dpa.pensjonsart as PENSJONSART_BESKRIVELSE,
        dpa.pk_dim_pensjonsart as PENSJONSART_ID,
        f.PK_DIM_TID_GYLDIG_FRA,
        to_date(to_varchar(f.PK_DIM_TID_GYLDIG_FRA), 'YYYYMMDD') as UTTAK_FRA_DT,
        dpa.ANSATTFORHOLD_KD,
        dpe.pensjon_nr
    from PROD.FELLES_INNSIKT.FKT_BEREGNET_PENSJON f
        join PROD.FELLES_INNSIKT.DIM_PENSJONSART dpa on f.PK_DIM_PENSJONSART = dpa.PK_DIM_PENSJONSART
        join PROD.FELLES_INNSIKT.DIM_PENSJONSPRODUKT dpr on f.PK_DIM_PENSJONSPRODUKT = dpr.PK_DIM_PENSJONSPRODUKT
        join PROD.PERSON_INNSIKT.DIM_PERSON dp on f.PK_DIM_PERSON = dp.PK_DIM_PERSON
        join PROD.FELLES_INNSIKT.DIM_PENSJON dpe on f.PK_DIM_PERSON  = dpe.PK_DIM_PERSON 
        left join PROD.PERSON_INNSIKT.DIM_PERSON dav on f.PK_DIM_PERSON_AVDOED = dav.PK_DIM_PERSON
        -- stillingsforhold sjekkes på avdød for ETP og BAR, ellers på pensjonisten
        join STILLING_FORSVARET sf
            on case when dpa.PENSJONSPRODUKT_KD in ('ETP', 'BAR') then f.PK_DIM_PERSON_AVDOED else f.PK_DIM_PERSON end = sf.PK_DIM_PERSON
    where f.AVTALE_NR in (254604, 204446)
        and f.PK_DIM_PERSON > 0  -- utelater plassholder -1 (ukjent person)
        and f.SLETTET_I_KILDE_FLG = 0
        and f.ANNULLERT_FLG = 0
        and f.PENSJONSGRAD_PRS > 0
        and f.PK_DIM_TID_GYLDIG_FRA >= 20200101
        and f.PK_DIM_TID_GYLDIG_FRA <= 20261101
        --and dpa.PENSJONSTYPE_KD = 'UTB'
        and dp.SLETTET_I_KILDE_FLG = 0
        and dpe.slettet_i_kilde_flg = 0
        and dpe.teknisk_siste_versjon_flg = 1
        and dpe.annullert_flg = 0
),
-- Et produkt er kode + beskrivelse, slik at f.eks. Alderpensjon og Særalder (begge ALD) telles som to produkter
PRODUKT_ANTALL as (
    select
        PK_DIM_PERSON,
        array_agg(distinct PENSJONSPRODUKT_KD || '|' || coalesce(PENSJONSPRODUKT_BESKRIVELSE, '')) as PRODUKTER_NOKKEL
    from BASE
    group by PK_DIM_PERSON
),
-- Avdød fra personens ETP/BAR-rader (uavhengig av hovedprodukt). Ved flere avdøde velges laveste PK_DIM_PERSON_AVDOED.
AVDOED_ETTERLATTE as (
    select
        PK_DIM_PERSON,
        min(PK_DIM_PERSON_AVDOED) as PK_DIM_PERSON_AVDOED,
        min_by(SPK_PERSON_ID_AVDOED, PK_DIM_PERSON_AVDOED) as SPK_PERSON_ID_AVDOED,
        min_by(FOEDSELSNUMMER_AVDOED, PK_DIM_PERSON_AVDOED) as FOEDSELSNUMMER_AVDOED
    from BASE
    where PENSJONSPRODUKT_KD in ('ETP', 'BAR')
        and PK_DIM_PERSON_AVDOED > 0
    group by PK_DIM_PERSON
),
-- Personer med stilling i Forsvaret per 2026-11-01 som var i live den datoen (DOED_DT mangler eller er etter datoen).
-- Permisjon regnes som aktiv. Brukes på pensjonisten, eller avdød når raden kun har ett produkt og avdød er fylt ut.
AKTIV_I_FORSVARET as (
    select distinct s.PK_DIM_PERSON
    from STILLING_PER_DATO s
        join PROD.PERSON_INNSIKT.DIM_PERSON p on s.PK_DIM_PERSON = p.PK_DIM_PERSON
    where s.AKSJON_DT >= '2020-01-01'
        and s.START_STILLINGSFORHOLD_FOM_DT <= '2026-11-01'
        and (s.SLUTT_STILLINGSFORHOLD_TOM_DT >= '2026-11-01' or s.SLUTT_STILLINGSFORHOLD_TOM_DT is null)
        and (p.DOED_DT is null or p.DOED_DT > '2026-11-01')
),
-- Én rad per person. Uføre prioriteres som hovedprodukt hvis personen har det i perioden, ellers tidligste uttak.
-- Øvrige produkter havner i ANDRE_PRODUKTER.
NYUTTAK as (
    select *
    from BASE
    qualify row_number() over (
        partition by PK_DIM_PERSON
        order by
            case when PENSJONSPRODUKTGRUPPE = 'Uføre' then 0 else 1 end,
            PK_DIM_TID_GYLDIG_FRA,
            PENSJONSPRODUKT_KD,
            PENSJONSPRODUKT_BESKRIVELSE,
            PK_DIM_PERSON_AVDOED nulls last,
            ANSATTFORHOLD_KD
    ) = 1
),
RESULTAT as (
    select
        n.PK_DIM_PERSON,
        n.SPK_PERSON_ID,
        n.FOEDSELSNUMMER,
        n.FOEDT_AAR,
        iff(n.FOEDT_AAR >= 1963, 1, 0) as OMFATTET_AV_NOTP,
        coalesce(n.PK_DIM_PERSON_AVDOED, e.PK_DIM_PERSON_AVDOED) as PK_DIM_PERSON_AVDOED,
        coalesce(n.SPK_PERSON_ID_AVDOED, e.SPK_PERSON_ID_AVDOED) as SPK_PERSON_ID_AVDOED,
        coalesce(n.FOEDSELSNUMMER_AVDOED, e.FOEDSELSNUMMER_AVDOED) as FOEDSELSNUMMER_AVDOED,
        n.PENSJONSPRODUKT_KD as PENSJONSPRODUKT,
        n.PENSJONSPRODUKT_BESKRIVELSE as PENSJONSPRODUKT_BESKRIVELSE,
        n.PENSJONSPRODUKTGRUPPE,
        n.PENSJON_NR,
        n.PENSJONSART_ID,
        n.PENSJONSART_BESKRIVELSE,
        n.UTTAK_FRA_DT as UTTAK_DATO,
        n.PK_DIM_TID_GYLDIG_FRA as UTTAK_FRA_DT_NUM,
        n.ANSATTFORHOLD_KD,
        array_size(a.PRODUKTER_NOKKEL) as ANTALL_PRODUKTER,
        array_remove(a.PRODUKTER_NOKKEL, (n.PENSJONSPRODUKT_KD || '|' || coalesce(n.PENSJONSPRODUKT_BESKRIVELSE, ''))::variant) as ANDRE,
        iff(ak.PK_DIM_PERSON is not null, 1, 0) as AKTIV_I_FORSVARET_20261101
    from NYUTTAK n
        join PRODUKT_ANTALL a on n.PK_DIM_PERSON = a.PK_DIM_PERSON
        left join AVDOED_ETTERLATTE e on n.PK_DIM_PERSON = e.PK_DIM_PERSON
        -- ett produkt og avdød fylt ut: flagget gjelder avdød. Ellers (flere produkter, uavhengig av avdød, eller ingen avdød): flagget gjelder pensjonisten.
        left join AKTIV_I_FORSVARET ak
            on ak.PK_DIM_PERSON = case
                when array_size(a.PRODUKTER_NOKKEL) = 1
                     and coalesce(n.PK_DIM_PERSON_AVDOED, e.PK_DIM_PERSON_AVDOED) is not null
                    then coalesce(n.PK_DIM_PERSON_AVDOED, e.PK_DIM_PERSON_AVDOED)
                else n.PK_DIM_PERSON
            end
)
select
    SPK_PERSON_ID,
    --PK_DIM_PERSON,
    FOEDSELSNUMMER,
    FOEDSELSNUMMER_AVDOED,
    FOEDT_AAR,
    OMFATTET_AV_NOTP,
    PENSJONSPRODUKT,
    PENSJONSPRODUKT_BESKRIVELSE,
    PENSJONSPRODUKTGRUPPE,
    PENSJON_NR,
    UTTAK_DATO,
    PENSJONSART_ID,
    PENSJONSART_BESKRIVELSE,
    --ANSATTFORHOLD_KD,
    ANTALL_PRODUKTER as ANTALL_PENSJONSPRODUKTER,
    case when ANTALL_PENSJONSPRODUKTER = 1 then 'ETT_PRODUKT' else 'MINST_TO_PRODUKTER' end as GRUPPE,
    nullif(array_to_string(transform(ANDRE, x -> split_part(x::string, '|', 1)), ', '), '') as ANDRE_PENSJONSPRODUKTER,
    nullif(array_to_string(transform(ANDRE, x -> split_part(x::string, '|', 1) || ' (' || split_part(x::string, '|', 2) || ')'), ', '), '') as ANDRE_PENSJONSPRODUKTER_BESKRIVELSE,
    AKTIV_I_FORSVARET_20261101
from RESULTAT
-- Kun personer med minst to pensjonsprodukter
where ANTALL_PRODUKTER >= 2
-- Uføre først, deretter Alder, AFP, Etterlatte, øvrige sist
order by
    GRUPPE,
    case PENSJONSPRODUKTGRUPPE
        when 'Uføre' then 1
        when 'Alder' then 2
        when 'AFP' then 3
        when 'Etterlatte' then 4
        else 5
    end,
    PK_DIM_PERSON;