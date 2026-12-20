# Vehicle Safety & Insurance Risk Engine

**Which vehicles show the most safety warning signs?** I answer that with free US government data, an automated cloud pipeline and nine interactive dashboards.

**[See the full case study](https://joeldataportfolio.streamlit.app/nhtsa_vehicle_risk)** · **[Explore the dashboards on Tableau](https://public.tableau.com/app/profile/joel.mutiso/viz/NHTSA_Analysis)**

![Models with the most and fewest reported problems, with a tooltip showing what owners report](docs/images/reported_problems.jpg)

## The project in 30 seconds

- **The problem:** US safety data is public, but it is spread over separate files and hard to compare.
- **What I built:** a pipeline that collects the data every Sunday, cleans it, tests it and updates the dashboards. No manual work and a $0 budget.
- **The result:** two ratings that compare vehicles, plus clear answers to 12 questions about vehicle safety.

| Data | Amount |
|---|---|
| Vehicle complaints | 800,141 |
| Vehicle recall records | 223,000 |
| Deaths in fatal crashes, 2017 to 2024 | 315,900 |
| Vehicles with decoded specs | 16,447 |

*Figures in this README are from December 2026. The case study page shows the latest ones.*

## What I found

- **A jump in complaints does not warn of a recall.** 31% of jumps were followed by a recall. So were 31% of ordinary busy months.
- **Vehicle type matters in a collision.** When a pickup and a car collide and people die, 81% of the dead were in the car.
- **Crash-test stars barely match what owners report.** 98% of rated vehicles get 4 or 5 stars, so the stars can hardly tell them apart.
- **Mississippi has the highest road death rate,** about twice the US average. California has the most deaths, but also the most people.

![Who dies when two vehicles of different types collide](docs/images/who_dies_in_collisions.jpg)

## The two ratings

**1. Vehicle risk rating.** It combines crash severity, crash-test results and complaints with recalls. The viewer sets how much each part counts and the ranking moves.

![Vehicle risk rating dashboard with weight sliders](docs/images/risk_rating.jpg)

**2. Reported problems score.** It ranks 137 models from 0 (fewest problems) to 10 (most), each against its own type: vans with vans, SUVs with SUVs.

Popular cars get more complaints simply because there are more of them. The data has no sales figures, so I estimated how common each model is from how often it appears in fatal crashes that another driver started.

## How it works

```mermaid
flowchart LR
    A[NHTSA public data] --> B[Python<br/>collects the files]
    B --> C[Cloud Storage<br/>keeps the originals]
    C --> D[BigQuery + dbt<br/>cleans, tests, scores]
    D --> E[Google Sheets]
    E --> F[Tableau dashboards]
    E --> G[Portfolio page]
    H[Cloud Scheduler<br/>every Sunday] -.starts.-> B
```

The data passes through three layers: **raw** (as received), **staging** (cleaned) and **gold** (ready for the dashboards).

## Skills shown

| Skill | Where to look |
|---|---|
| **SQL and data modelling** | [`nhtsa_dbt/models`](nhtsa_dbt/models): staging and gold tables in dbt and BigQuery |
| **Python** | [`vpic_pipeline.py`](orchestration/include/nhtsa/vpic_pipeline.py): collects and loads the data |
| **Machine learning** | [`train_severity.py`](ml/train_severity.py): logistic regression compared with XGBoost. [`02_bigquery_ml_kmeans.sql`](sql/02_bigquery_ml_kmeans.sql): groups vehicles by their specs |
| **Cloud automation** | [`cloudrun`](cloudrun): the weekly job on Google Cloud, in Docker |
| **Data quality** | [`nhtsa_dbt/tests`](nhtsa_dbt/tests): a failed test stops the run before bad data reaches a dashboard |
| **Statistics** | [My seven rules against bias](learning-log.md#bias-rules-whole-project), and the [tests of whether complaints predict recalls](nhtsa_dbt/models/gold/gold_page_stats.sql) |
| **Streaming** | [`complaints_stream.py`](orchestration/include/nhtsa/complaints_stream.py): replays complaints through Kafka, as practice |

## Three decisions I'm happy to explain

- **I chose the simpler model.** XGBoost was only slightly better than logistic regression (AUC 0.855 against 0.850), so I kept the one I can explain.
- **I tested my own ratings.** I doubled each weight in turn. Only 5 of the 20 riskiest vehicles stayed in the top 20 every time, which is why viewers can change the weights.
- **I test the words, not only the numbers.** A check warns me when a sentence on the case study page stops being true after new data arrives.

## What it can't tell you

- Complaints show what owners report, not proven defects or how often cars fail.
- The number of cars on the road is an estimate, not a sales figure.
- The ratings are my own. They are not an insurance price, not the chance of a crash and not buying advice.

## Built with

Python · SQL · BigQuery · BigQuery ML · dbt · scikit-learn · Google Cloud Run · Cloud Scheduler · Docker · Airflow · Kafka · Tableau

## About me

I'm Joel Mutiso, a data analyst. See [my portfolio](https://joeldataportfolio.streamlit.app) for more projects and ways to contact me.

*Independent project using public NHTSA data. Not affiliated with or endorsed by NHTSA.*
