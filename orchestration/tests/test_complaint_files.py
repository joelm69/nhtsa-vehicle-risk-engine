"""complaint_files() must follow NHTSA's yearly rename without a code change."""

from include.nhtsa.vpic_pipeline import complaint_files

PUBLISHED_2026 = {"COMPLAINTS_RECEIVED_2015-2019", "COMPLAINTS_RECEIVED_2020-2024", "COMPLAINTS_RECEIVED_2025-2026"}


def test_today():
    assert complaint_files(2026, PUBLISHED_2026.__contains__) == sorted(PUBLISHED_2026)


def test_january_before_rename_uses_last_years_name():
    assert complaint_files(2027, PUBLISHED_2026.__contains__)[-1] == "COMPLAINTS_RECEIVED_2025-2026"


def test_after_rename():
    published = {"COMPLAINTS_RECEIVED_2015-2019", "COMPLAINTS_RECEIVED_2020-2024", "COMPLAINTS_RECEIVED_2025-2027"}
    assert complaint_files(2027, published.__contains__)[-1] == "COMPLAINTS_RECEIVED_2025-2027"


def test_new_block_not_published_yet_is_skipped():
    published = {"COMPLAINTS_RECEIVED_2015-2019", "COMPLAINTS_RECEIVED_2020-2024", "COMPLAINTS_RECEIVED_2025-2029"}
    assert complaint_files(2030, published.__contains__) == sorted(published)
