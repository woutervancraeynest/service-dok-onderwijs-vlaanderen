module Onderwijs
  # Goal frameworks of the Onderwijsdoelen filters API (/onderwijsdoelen/filters/{code}).
  # Each framework fixes the parameters (vaste_filters) that select one level and version.
  module Frameworks
    LIST = {
      "KO_V2_0" => "Kleuteronderwijs - minimumdoelen (versie 2.0)",
      "LO_V2_0" => "Lager onderwijs - minimumdoelen 4de/6de leerjaar (versie 2.0)",
      "BKO_V2_0" => "Buitengewoon kleuteronderwijs - minimumdoelen (versie 2.0)",
      "BLO_V2_0" => "Buitengewoon lager onderwijs - minimumdoelen (versie 2.0)",
      "KO_V1_0" => "Kleuteronderwijs - ontwikkelingsdoelen (versie 1.0, oud)",
      "LO_V1_0" => "Lager onderwijs - eindtermen (versie 1.0, oud)",
      "BKO_V1_0" => "Buitengewoon kleuteronderwijs (versie 1.0, oud)",
      "BLO_V1_0" => "Buitengewoon lager onderwijs (versie 1.0, oud)",
      "BLO_BASISAANBOD_TYPE2_3_EN_7_V1_0" => "Buitengewoon lager onderwijs basisaanbod, type 2, 3 en 7 (versie 1.0)",
      "BLO_TYPE1_EN_8_V1_0" => "Buitengewoon lager onderwijs type 1 en 8 (versie 1.0)",
      "SO_1STE_GRAAD_V2_1" => "Secundair onderwijs 1ste graad - na modernisering, herwerkt (versie 2.1)",
      "SO_1STE_GRAAD_V2_0" => "Secundair onderwijs 1ste graad - na modernisering, niet herwerkt (versie 2.0)",
      "SO_1STE_GRAAD_V1_0" => "Secundair onderwijs 1ste graad - voor modernisering (versie 1.0)",
      "SO_2DE_GRAAD_V2_1" => "Secundair onderwijs 2de graad - na modernisering (versie 2.1)",
      "SO_2DE_GRAAD_V2_0" => "Secundair onderwijs 2de graad - na modernisering tot 31/8/24 (versie 2.0)",
      "SO_2DE_GRAAD_V1_0" => "Secundair onderwijs 2de graad - voor modernisering (versie 1.0)",
      "SO_3DE_GRAAD_V2_1" => "Secundair onderwijs 3de graad - na modernisering (versie 2.1)",
      "SO_3DE_GRAAD_V2_0" => "Secundair onderwijs 3de graad - na modernisering, vernietigd (versie 2.0)",
      "SO_3DE_GRAAD_V1_0" => "Secundair onderwijs 3de graad - voor modernisering (versie 1.0)",
      "SO_3DE_GRAAD_3DE_LEERJAAR_V2_1" => "Secundair onderwijs 7de leerjaar gericht op hoger onderwijs (versie 2.1)",
      "SO_3DE_GRAAD_3DE_LEERJAAR_BSO_V2_1" => "Secundair onderwijs 7de leerjaar bso gericht op hoger onderwijs (versie 2.1)",
      "SO_3DE_GRAAD_3DE_LEERJAAR_BSO_V1_0" => "Secundair onderwijs 3de graad 3de leerjaar bso (versie 1.0)",
      "BSO_1STE_GRAAD_OV4_V2_1" => "Buitengewoon secundair OV4 1ste graad - herwerkt (versie 2.1)",
      "BSO_1STE_GRAAD_OV4_V2_0" => "Buitengewoon secundair OV4 1ste graad - niet herwerkt (versie 2.0)",
      "BSO_1STE_GRAAD_OV4_V1_0" => "Buitengewoon secundair OV4 1ste graad - voor modernisering (versie 1.0)",
      "BSO_2DE_GRAAD_OV4_V2_1" => "Buitengewoon secundair OV4 2de graad - na modernisering (versie 2.1)",
      "BSO_2DE_GRAAD_OV4_V2_0" => "Buitengewoon secundair OV4 2de graad - tot 31/8/24 (versie 2.0)",
      "BSO_2DE_GRAAD_OV4_V1_0" => "Buitengewoon secundair OV4 2de graad - voor modernisering (versie 1.0)",
      "BSO_3DE_GRAAD_OV4_V2_1" => "Buitengewoon secundair OV4 3de graad - na modernisering (versie 2.1)",
      "BSO_3DE_GRAAD_OV4_V2_0" => "Buitengewoon secundair OV4 3de graad - vernietigd (versie 2.0)",
      "BSO_3DE_GRAAD_OV4_V1_0" => "Buitengewoon secundair OV4 3de graad - voor modernisering (versie 1.0)",
      "BSO_3DE_GRAAD_3DE_LEERJAAR_OV4_V2_1" => "Buitengewoon secundair OV4 7de leerjaar gericht op hoger onderwijs (versie 2.1)",
      "BSO_3DE_GRAAD_3DE_LEERJAAR_BSO_OV4_V2_1" => "Buitengewoon secundair OV4 7de leerjaar bso (versie 2.1)",
      "BSO_3DE_GRAAD_3DE_LEERJAAR_BSO_OV4_V1_0" => "Buitengewoon secundair OV4 3de graad 3de leerjaar bso (versie 1.0)",
      "BSO_OV_1_3" => "Buitengewoon secundair opleidingsvorm 1-3",
      "BSO_OV1" => "Buitengewoon secundair opleidingsvorm 1",
      "BSO_OV2" => "Buitengewoon secundair opleidingsvorm 2",
      "BSO_OV3" => "Buitengewoon secundair opleidingsvorm 3",
      "OKAN_V1_0" => "OKAN - Nederlands voor nieuwkomers",
      "DKO_1STE_GRAAD_V1_0" => "Deeltijds kunstonderwijs 1ste graad",
      "DKO_2DE_GRAAD_V1_0" => "Deeltijds kunstonderwijs 2de graad",
      "DKO_3DE_GRAAD_V1_0" => "Deeltijds kunstonderwijs 3de graad",
      "DKO_4DE_GRAAD_V2_1" => "Deeltijds kunstonderwijs 4de graad (versie 2.1)",
      "DKO_4DE_GRAAD_V2_0" => "Deeltijds kunstonderwijs 4de graad (versie 2.0)",
      "BASIS_EDU" => "Volwassenenonderwijs - basiseducatie",
      "SO_VWO" => "Secundair volwassenenonderwijs",
      "LERAREN_OPL" => "Hoger onderwijs - lerarenopleiding (basiscompetenties)"
    }.freeze

    # Current modernised goals (minimumdoelen in BaO, eindtermen/minimumdoelen in SO).
    MINIMUM_GOAL_LEVELS = {
      "kleuter" => "KO_V2_0",
      "lager" => "LO_V2_0",
      "buitengewoon_kleuter" => "BKO_V2_0",
      "buitengewoon_lager" => "BLO_V2_0",
      "so_1ste_graad" => "SO_1STE_GRAAD_V2_1",
      "so_2de_graad" => "SO_2DE_GRAAD_V2_1",
      "so_3de_graad" => "SO_3DE_GRAAD_V2_1",
      "so_7de_jaar" => "SO_3DE_GRAAD_3DE_LEERJAAR_V2_1",
      "buso_ov4_1ste_graad" => "BSO_1STE_GRAAD_OV4_V2_1",
      "buso_ov4_2de_graad" => "BSO_2DE_GRAAD_OV4_V2_1",
      "buso_ov4_3de_graad" => "BSO_3DE_GRAAD_OV4_V2_1"
    }.freeze

    # All query parameters of GET /onderwijsdoelen/onderwijsdoel except paging and zoek.
    GOAL_PARAMETERS = %w[
      versie geldig onderwijsniveau onderwijssoort so_graad stroom so_gr2_onderwijsvorm so_gr3_onderwijsvorm
      so_gr3_lj3_onderwijsvorm so_gr2_finaliteit so_gr3_finaliteit opleidingsvorm buso_graad buso_stroom
      buso_gr2_onderwijsvorm buso_gr3_onderwijsvorm buso_gr3_lj3_onderwijsvorm buso_gr2_finaliteit buso_gr3_finaliteit
      bo_onderwijs_subniveau blo_onderwijstype bko_onderwijstype vwo_onderwijs_subniveau vwo_so_graad
      vwo_so_gr2_onderwijsvorm vwo_so_gr3_onderwijsvorm aav dko_graad ho_onderwijs_subniveau vlaamse_sleutelcompetentie
      wetenschapsdomein studierichting structuuronderdeel_groep_nummer vakdiscipline vakoverschrijdend indeling
      leergebiedoverschrijdend onderwijsdoel_type attitudinaal leerjaar
    ].freeze

    VALIDITY = ["Geldig", "Niet meer geldig", "Nog niet geldig", "Onbekend"].freeze
  end
end
