# Myntra Commerce Conversion & Growth Analytics

> **Business question:** Where should the next conversion experiment start?
>
> Investigate Accessories product discovery first, then test a specific improvement if research confirms a problem.

![Project](https://img.shields.io/badge/Project-Data%20Analytics-FF3F6C)
![SQL](https://img.shields.io/badge/SQL-SQLite-003B57?logo=sqlite)
![Power BI](https://img.shields.io/badge/Power%20BI-Dashboard-F2C811?logo=powerbi)
![Python](https://img.shields.io/badge/Python-Analysis-3776AB?logo=python)
![Data](https://img.shields.io/badge/Data-Synthetic-orange)

---

## 1. Business Context

In this simulated marketplace, the Conversion and Growth team must choose where to spend its next research sprint.

As the product analyst, I compared the shopping journey, acquisition sources and return behaviour. The decision is whether to investigate:

- Product discovery
- Checkout improvements
- Customer re-engagement

The evidence supports a research priority, with the effect of any redesign still unknown.

---

## 2. Dataset

The supplied GA4-style dataset is synthetic and covers September to November 2026.

### Dataset Overview

| Metric | Value |
|---|---:|
| Events | 150,011 |
| Anonymous users | 5,404 |
| Sessions | 13,791 |
| Orders | 251 |
| Purchasing sessions | 248 |
| Catalogue products | 3,007 |
| Recorded purchase value | ₹3,91,477 |
| Analysis period | September–November 2026 |

**Disclaimer:** These figures do not describe actual Myntra performance. This project uses synthetic data for portfolio purposes.

### Data Model

| Table | Grain | Key Fields |
|---|---|---|
| `fact_events` | One event | User, session, timestamp, event name, items |
| `dim_products` | One catalogue product | Item ID, category, selling price |
| `fact_sessions` | One user and session combination | Device, source, stage reach |
| `fact_orders` | One transaction | Transaction ID, purchase value |
| `fact_order_items` | One order line | Transaction ID, item ID, quantity |
| `fact_session_products` | One session and product pair | View and later cart timestamps |

The session key combines `user_pseudo_id` and `ga_session_id`.

Dates use `Asia/Kolkata`. Validation found no duplicate orders, unmatched order items or revenue difference between the analytical tables.

---

## 3. Methodology

### SQL Analysis

Used SQLite to build the analytical tables and exports the results.

The ordered funnel requires each event to follow the preceding stage. Listing views are optional because a source such as Instagram can send a shopper directly to a product page.

Independent stage reach answers a different question and remains available in the project.

### Weekly Shapley Contribution Analysis

Weekly purchase value is calculated using:

```text
Purchase Value =
Sessions
× Session Conversion Rate
× Orders per Purchasing Session
× Average Order Value
```

Shapley decomposition averages each factor's marginal contribution across all 24 replacement orders.

The contributions reconcile to the observed change before rounding. They describe the arithmetic of the change and cannot establish causality.

### Statistical Analysis

- Device comparisons and weekly changes use user-cluster bootstrap checks.
- Holm adjustment accounts for multiple comparisons.
- Checkout standardisation compares devices on shared source and visit-type groups.
- A regularised logistic regression uses information available at checkout entry and a chronological November holdout.

---

## 4. Key Findings

### 4.1 Most Product Viewers Stop Before Cart

Of 7,399 sessions with a product view, 1,157 later added to cart.

The full ordered path ended in 63 purchasing sessions. Across all routes, 248 sessions purchased, so the strict path captures only part of the journey.

| Ordered Funnel Stage | Sessions |
|---|---:|
| Product view | 7,399 |
| Cart after view | 1,157 |
| Checkout after cart | 169 |
| Purchase after checkout | 63 |


**Business takeaway**

Investigate the paths shoppers actually use before treating every skipped stage as friction. Instagram and other acquisition sources can send shoppers directly to product pages.

---

### 4.2 Conversion Offset Gains in the Week Starting 23 November

Purchase value rose ₹2,359 from the previous week.

Higher AOV contributed about ₹5,694 and sessions about ₹4,458. Lower conversion offset roughly ₹7,960. Orders per purchasing session added ₹166.

| Factor | Contribution |
|---|---:|
| Sessions | +₹4,458 |
| Conversion rate | −₹7,960 |
| Orders per purchasing session | +₹166 |
| Average order value | +₹5,694 |
| **Net change** | **+₹2,359** |

Rounded components can differ slightly from the net.

**Business takeaway**

More sessions and higher order value helped offset lower conversion. Weekly changes were inconclusive after multiple-comparison adjustment. The chart explains the observed movement without establishing a sustained trend.

---

### 4.3 Mobile Checkout Shows No Demonstrated Disadvantage

Raw completion was 49.2% on mobile and 46.5% on desktop.

After standardising shared groups, the rates were 48.5% and 47.6%.

| Device | Checkout Completion |
|---|---:|
| Mobile | 49.2% |
| Desktop | 46.5% |
| Tablet | 30.0% |

Tablet has only 10 checkout starts, so its result is especially uncertain.

**Business takeaway**

The small adjusted difference does not establish equivalence. The data provides no observed reason to prioritise a mobile checkout redesign without additional evidence.

---

### 4.4 Push and Email Brought Higher-Value Sessions

| Acquisition Source | Purchase Value per Session |
|---|---:|
| Web push | ₹150 |
| Email | ₹106 |
| Direct | ₹20 |


**Business takeaway**

Audience intent may differ across sources. Without spend and margin, these values cannot establish channel profitability.

A randomised holdout can help determine whether outreach generates additional purchases.

---

### 4.5 Accessories Merits a Closer Look

Accessories recorded 143 later cart additions from 1,911 viewed session–product pairs, or 7.48%.

Topwear recorded 255 of 3,142, or 8.12%.

| Category | Viewed Pairs | Later Cart Pairs | Progression |
|---|---:|---:|---:|
| Accessories | 1,911 | 143 | 7.48% |
| Topwear | 3,142 | 255 | 8.12% |


**Business takeaway**

The difference is modest and may reflect product mix or browsing intent. Accessories is a reasonable research candidate because it has substantial viewing activity and relatively low cart progression.

---

### 4.6 Wishlist Use Coincides With More Returns

About 26% of eligible wishlist users returned within seven days, compared with 18% of non-users.


**Business takeaway**

Users chose whether to use the wishlist. This comparison does not measure the effect of a reminder.

A controlled re-engagement experiment could establish whether reminders change behaviour.

---

### 4.7 Checkout Prediction Needs More Evidence

The November checkout model flagged 63 sessions and identified 36 of 101 abandoners.

| Model Metric | Result |
|---|---:|
| Precision | 57.1% |
| Recall | 35.6% |
| Flagged sessions | 63 |
| Correctly flagged abandoners | 36 |

Its Brier score was slightly worse than a constant forecast.


**Business takeaway**

The model missed most abandoners. Targeted checkout assistance needs stronger predictive evidence before deployment.

---

### 4.8 Hypothetical Checkout Opportunity

A separate sensitivity analysis estimated the purchase value associated with assumed improvements in checkout completion.

| Assumed Improvement | Estimated Additional Purchase Value |
|---|---:|
| 1 percentage point | ₹8,048 |
| 3 percentage points | ₹24,144 |
| 5 percentage points | ₹40,239 |


**Business takeaway**

A 3 percentage-point increase across 516 checkout starts implies about ₹24,144 in extra purchase value over the observed period.

This estimate assumes unchanged AOV and one additional order per incremental purchasing session. It is hypothetical and does not represent measured uplift or profit.

---

## 5. Business Recommendation

### Investigate Accessories Product Discovery First

**Product Research**

Investigate whether shoppers can easily find size, material and other useful information on Accessories pages.

**Product Engineering**

If research identifies a specific problem, test the clearer page against the current one.

- Randomly assign eligible users to the two versions.
- Keep each user in the same group across sessions.
- Measure cart progression and purchase conversion.
- Monitor page speed and collect returns data as a guardrail.

**Growth**

Prepare a re-engagement holdout if discovery research finds no specific issue.

No uplift has been measured. The recommendation is to investigate Accessories first and test a specific improvement if the research supports it.

---

## 6. Limitations and Assumptions

- Anonymous IDs approximate users.
- The seven-day return measure requires a complete follow-up window.
- Purchase value includes shipping and coupon adjustments.
- Purchase value does not measure platform commission or profit.
- The data lacks experiment assignments, channel spend, margin, stock and return outcomes.
- Bootstrap intervals assume independent users and do not capture shared calendar shocks.
- Small segments carry substantial uncertainty.
- Checkout scenarios assume uplift and unchanged order value.
- The checkout scenario cannot estimate the effect of the proposed discovery test.

---

## 7. Tools and Technologies

This project was developed using OpenAI Codex as an AI development partner.

Codex supported the project across the following areas

- SQL query development and data modelling
- Data validation and KPI calculations
- Python-based statistical analysis and predictive modelling
- Power BI dashboard development and design
- Business interpretation and recommendations
- Documentation and presentation preparation

The project demonstrates an AI-assisted analytics workflow, with an emphasis on reproducible calculations, transparent assumptions and evidence-based business recommendations.

| Tool | Purpose |
|---|---|
| SQL / SQLite | Data modelling, validation and analysis |
| Power BI | Interactive dashboard and business reporting |
| Python | Data loading, statistical checks and predictive modelling |
| Pandas | Data preparation and model evaluation |
| Scikit-learn | Logistic regression and model evaluation |

---

## 8. Repository Structure

```text
myntra-conversion-growth-analytics/
│
├── README.md
├── Myntra_Commerce_Analysis.sql
├── Myntra Dashboard.pbix
│
├── Myntra_Analytics/
│   ├── sql/
│   ├── results/
│   ├── figures/
│   ├── analysis.sqlite
│   ├── analysis.md
│   ├── recommendation.md
│   ├── kpis.md
│   ├── interview.md
│   ├── run.py
│   ├── bootstrap_analysis.py
│   ├── monthly_analysis.py
│   ├── checkout_model.py
│   ├── validate.py
│   ├── build_dashboard.py
│   ├── dashboard.html
│   └── requirements.txt
│
├── Myntra_Commerce_Analytics_Presentation.pptx
├── Myntra_Project_Walkthrough.docx
└── Myntra_Cover_Slide.pptx
```

### File Guide

| Location | Contents |
|---|---|
| `sql/` | Ordered SQL scripts for models, checks and analysis |
| `results/` | CSV and JSON query outputs, statistical checks and model results |
| `figures/` | Charts embedded in this README |
| `analysis.md` | Answers to the ten business questions |
| `recommendation.md` | Decision memo |
| `kpis.md` | Metric definitions |
| `interview.md` | Interview practice |
| `run.py` | Archive loader and SQL runner |
| `Myntra Dashboard.pbix` | Power BI dashboard |
| `Myntra_Commerce_Analysis.sql` | Consolidated SQL analysis |

---

## 9. How to Reproduce the Analysis

### Requirements

- Python 3
- SQLite with JSON support
- Original synthetic Myntra dataset ZIP
- Power BI Desktop for opening the `.pbix` report

### Step 1 — Load the Dataset

Open a terminal inside `Myntra_Analytics/` and run the following command.

```powershell
python run.py "D:\Downloads\Myntra Dataset.zip"
```

Replace the path with the location of the dataset on your computer.

### Step 2 — Install Dependencies

```powershell
python -m pip install -r requirements.txt
```

### Step 3 — Run Statistical Analysis

```powershell
python bootstrap_analysis.py
python monthly_analysis.py
```

### Step 4 — Run the Checkout Model

```powershell
python checkout_model.py
```

### Step 5 — Validate Results

```powershell
python validate.py
```

### Step 6 — Generate the Offline Dashboard

```powershell
python build_dashboard.py
```

Open `dashboard.html` in your browser.

For the Power BI report, open `Myntra Dashboard.pbix` in Power BI Desktop.

### Run the Consolidated SQL File

Open `Myntra_Commerce_Analysis.sql` in a SQLite-compatible editor and connect to `Myntra_Analytics/analysis.sqlite`.

Run the file to rebuild the analytical tables and views. The script preserves the raw event and product tables.

The SQL is organised into:

1. Data preparation and validation
2. Conversion funnel
3. Weekly purchase value and Shapley contributions
4. Device conversion
5. Checkout analysis
6. Acquisition effectiveness
7. Product discovery
8. Retention
9. Checkout modelling features
10. Opportunity scenarios and decision inputs

The statistical bootstrap and fitted logistic regression are performed in the companion Python scripts.

---

## 10. Power BI Dashboard

The report contains six analytical views.

| Page | Purpose |
|---|---|
| Executive Overview | Conversion, sessions, orders and purchase value |
| Revenue Drivers | Weekly purchase value and Shapley contributions |
| Checkout Page Analysis | Checkout completion by device |
| Acquisition Effectiveness | Purchase value per session by source |
| Product Discovery | Category-level view-to-cart progression |
| Retention & Opportunity | Return behaviour and hypothetical scenarios |

---

## 11. Skills Demonstrated

- SQL joins, CTEs and window functions
- Event-level data modelling
- Conversion funnel analysis
- KPI definition and validation
- Shapley contribution analysis
- Statistical testing and uncertainty interpretation
- Customer segmentation
- Retention cohort analysis
- Predictive modelling
- Power BI dashboard development
- Business recommendations

---

## 12. Final Conclusion

The analysis identifies Accessories product discovery as a useful first research priority.

The next step is to understand why shoppers view Accessories without adding them to cart. If research confirms a specific information gap, the team can test a clearer product page using a controlled experiment.

The dataset does not establish the impact of a redesign. The proposed experiment would provide that evidence.

---

## Disclaimer

This is an independent portfolio project using synthetic GA4-style data.

The analysis does not represent actual Myntra performance. No affiliation or endorsement by Myntra is implied.
