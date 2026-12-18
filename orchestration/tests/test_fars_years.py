"""fars_years_to_load() must load each published crash year once, and skip years NHTSA has not published."""

from include.nhtsa.vpic_pipeline import fars_years_to_load

PUBLISHED = {2017, 2018, 2019, 2020, 2021, 2022, 2023, 2024}


def test_first_run_loads_every_published_year():
    assert fars_years_to_load(2026, set(), PUBLISHED.__contains__) == [2017, 2018, 2019, 2020, 2021, 2022, 2023, 2024]


def test_loaded_years_are_skipped():
    loaded = {f"raw_fars_accident_{y}" for y in PUBLISHED} | {"raw_ncap"}
    assert fars_years_to_load(2026, loaded, PUBLISHED.__contains__) == []


def test_new_year_once_published():
    loaded = {f"raw_fars_accident_{y}" for y in PUBLISHED}
    assert fars_years_to_load(2027, loaded, (PUBLISHED | {2025}).__contains__) == [2025]
