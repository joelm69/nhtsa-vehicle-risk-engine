"""Crash-severity model: in a fatal two-vehicle crash, how likely is this vehicle's driver to be the one who dies?

Compares a logistic regression with XGBoost on crashes from a year neither has seen, then refits the logistic one on
every year and writes its formula to a dbt seed, which gold_vehicle_risk_rating and the Tableau sliders use.
Rerun when a new FARS year is loaded. Run from the repo root:
PYTHONPATH=orchestration uv run --no-project --with scikit-learn --with xgboost --with pandas --with db-dtypes \
  --with google-cloud-bigquery --with google-cloud-storage --with requests python ml/train_severity.py
"""

from pathlib import Path

import numpy as np
import pandas as pd
from sklearn.compose import make_column_transformer
from sklearn.linear_model import LogisticRegression
from sklearn.metrics import brier_score_loss, log_loss, roc_auc_score
from sklearn.pipeline import make_pipeline
from sklearn.preprocessing import OneHotEncoder, StandardScaler
from xgboost import XGBClassifier

from include.nhtsa import vpic_pipeline as p

TEST_YEAR = 2024  # never used for fitting or tuning
TUNE_YEAR = 2023  # only decides when XGBoost stops
SEED = Path("nhtsa_dbt/seeds/severity_model_coefficients.csv")

VEHICLE_NUM, VEHICLE_CAT = ["curb_weight_lb", "vehicle_age"], ["vehicle_type"]
CRASH_NUM = ["driver_age", "driver_age_squared", "speed_limit_mph"]  # squared: young and old drivers do worse
CRASH_CAT = ["other_vehicle_type", "driver_sex", "is_rural", "is_dark", "impact_side"]


def load():
    # only drivers whose vehicle weight is known: the vehicles we score all need a weight too
    df = p._bq().query(f"select * from `{p.PROJECT}.nhtsa_gold.gold_severity_features` where curb_weight_lb is not null").to_dataframe()
    df["driver_age_squared"] = df["driver_age"].astype(float) ** 2
    num = VEHICLE_NUM + CRASH_NUM
    df[num] = df[num].astype(float)
    df[CRASH_NUM] = df[CRASH_NUM].fillna(df[CRASH_NUM].median())  # under 6% unknown; the vehicle columns are never null here
    df[VEHICLE_CAT + CRASH_CAT] = df[VEHICLE_CAT + CRASH_CAT].astype(object).where(df[VEHICLE_CAT + CRASH_CAT].notna(), "Unknown").astype(str)
    df["driver_died"] = df["driver_died"].astype(int)
    return df


def logistic(num, cat):
    parts = [(StandardScaler(), num)] if num else []
    if cat:
        parts.append((OneHotEncoder(handle_unknown="ignore"), cat))
    return make_pipeline(make_column_transformer(*parts), LogisticRegression(max_iter=2000))


def formula(model, num, cat):
    """The model as plain terms: log-odds = intercept + number x coefficient + one coefficient per category.
    Scaling is undone, so the formula takes pounds, years and mph."""
    scaler, onehot = model[0].transformers_[0][1], model[0].transformers_[1][1]
    coef = model[-1].coef_[0]
    raw = coef[: len(num)] / scaler.scale_
    terms = [("intercept", "", model[-1].intercept_[0] - (raw * scaler.mean_).sum())]
    terms += [(c, "", v) for c, v in zip(num, raw)]
    names = [(c, v) for c, values in zip(cat, onehot.categories_) for v in values]
    terms += [(c, v, w) for (c, v), w in zip(names, coef[len(num):])]
    return pd.DataFrame(terms, columns=["term", "category", "coefficient"])


def apply_formula(f, df):
    logit = f.loc[f.term == "intercept", "coefficient"].item()
    for term, category, w in f[f.term != "intercept"].itertuples(index=False):
        logit = logit + w * (df[term] if category == "" else (df[term] == category))
    return 1 / (1 + np.exp(-logit))


def report(name, y, pred):
    print(f"{name:<42} AUC {roc_auc_score(y, pred):.3f}  log loss {log_loss(y, pred):.3f}  Brier {brier_score_loss(y, pred):.3f}")


def main():
    df = load()
    fit, tune, test = df[df.crash_year < TUNE_YEAR], df[df.crash_year == TUNE_YEAR], df[df.crash_year == TEST_YEAR]
    assert not set(test.crash_id) & (set(fit.crash_id) | set(tune.crash_id))  # no crash on both sides of the split
    known = pd.concat([fit, tune])  # logistic has nothing to tune, so it also learns from the tune year
    y = test.driver_died
    print(f"fit {len(fit)}, tune {len(tune)}, test {len(test)} drivers; {y.mean():.1%} of test drivers died\n")

    report("No model (everyone gets the average)", y, [known.driver_died.mean()] * len(test))
    for name, num, cat in [
        ("Logistic: vehicle type", [], VEHICLE_CAT),
        ("Logistic: type + age", ["vehicle_age"], VEHICLE_CAT),
        ("Logistic: type + age + weight", VEHICLE_NUM, VEHICLE_CAT),
        ("Logistic: crash and driver only", CRASH_NUM, CRASH_CAT),
        ("Logistic: everything", VEHICLE_NUM + CRASH_NUM, VEHICLE_CAT + CRASH_CAT),
    ]:
        model = logistic(num, cat).fit(known, known.driver_died)
        pred = model.predict_proba(test)[:, 1]
        report(name, y, pred)

    cols = VEHICLE_NUM + CRASH_NUM + VEHICLE_CAT + CRASH_CAT
    X = df[cols].copy()
    X[VEHICLE_CAT + CRASH_CAT] = X[VEHICLE_CAT + CRASH_CAT].astype("category")
    xgb = XGBClassifier(n_estimators=2000, learning_rate=0.03, max_depth=4, subsample=0.8, colsample_bytree=0.8,
                        min_child_weight=20, enable_categorical=True, early_stopping_rounds=50, random_state=0)
    xgb.fit(X.loc[fit.index], fit.driver_died, eval_set=[(X.loc[tune.index], tune.driver_died)], verbose=False)
    xgb_pred = xgb.predict_proba(X.loc[test.index])[:, 1]
    report(f"XGBoost: everything ({xgb.best_iteration} trees)", y, xgb_pred)

    print("\nCalibration on the test year, logistic with everything (predicted vs actual % died, by tenth)")
    t = pd.DataFrame({"pred": pred, "y": y.values})
    print((t.groupby(pd.qcut(t.pred, 10, labels=False)).mean() * 100).round(1).to_string())

    num, cat = VEHICLE_NUM + CRASH_NUM, VEHICLE_CAT + CRASH_CAT
    final = logistic(num, cat).fit(df, df.driver_died)  # tested above: now learn from every year, 2024 included
    f = formula(final, num, cat)
    assert np.allclose(apply_formula(f, df), final.predict_proba(df)[:, 1])  # the exported formula IS the model
    f.to_csv(SEED, index=False, float_format="%.10g", lineterminator="\n")
    print(f"\n{len(f)} terms written to {SEED}\n{f.round(4).to_string(index=False)}")


if __name__ == "__main__":
    main()
