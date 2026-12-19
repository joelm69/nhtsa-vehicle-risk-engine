"""fars_to_load() must load each published crash year's files once, and skip years NHTSA has not published."""

from include.nhtsa.vpic_pipeline import FARS_FILES, fars_to_load

PUBLISHED = {2017, 2018, 2019, 2020, 2021, 2022, 2023, 2024}
ALL_LOADED = {f"raw_fars_{f}_{y}" for f in FARS_FILES for y in PUBLISHED}


def test_first_run_loads_every_file_of_every_published_year():
    assert fars_to_load(2026, set(), PUBLISHED.__contains__) == [(y, f) for y in sorted(PUBLISHED) for f in FARS_FILES]


def test_loaded_files_are_skipped():
    assert fars_to_load(2026, ALL_LOADED | {"raw_ncap"}, PUBLISHED.__contains__) == []


def test_new_year_once_published():
    assert fars_to_load(2027, ALL_LOADED, (PUBLISHED | {2025}).__contains__) == [(2025, f) for f in FARS_FILES]


def test_new_file_loads_for_years_whose_accidents_are_already_in():
    loaded = ALL_LOADED - {"raw_fars_vehicle_2019"}
    assert fars_to_load(2026, loaded, PUBLISHED.__contains__) == [(2019, "vehicle")]
