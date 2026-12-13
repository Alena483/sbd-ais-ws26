# 1. Design

One table log (raw records stay in it), with write-time work added. Both panels are pull queries on it.
Why: an index finds rows but does not count them, precomputed counts only pay off when many rows become few. The crash report has a selective filter, so an index fits. The error rate has no filter and about 3 groups per interval, so precomputed counts fit. Both panels use the computed columns, never an expression on timestamp or a regex at query time.
Settings: segments are sealed every 25,000 records (default in the example: 100,000), so the newest part without a star-tree stays small. A second star-tree (interval_start, severe_crash, user_id) is configured for the crash report.
Not A (only indexes on raw records): an index finds rows but does not count them, so the error rate would still read every record; TEXT_MATCH matches words, so crash would miss crashed. C (rollup table): Pinot would read the topic twice on the same 2 cores, which hurts Fresh and Fast, and a second table has to be kept.

# 2. Cost

- logs stores 2,220,200 rows; its sealed segments take 484 MB (star-trees and the inverted index included).
- Star-trees are built when a segment is sealed. This slows reading (visible as pauses in the "records read" output) and the consuming segments have no star-tree.

# 3. Inside Pinot

**How much less work (ui-stats.png).** My crash report scanned 84 values to find the rows and read 9,844 records (9,928 touched per query). The example scans about 2 million values to find a few thousand rows. Measured in the Query Console on the same table: my query numDocsScanned = 13,446, timeUsedMs = 374 (first, cold run).
**Operator (ui-plan.png):** read bottom up, FILTER_INVERTED_INDEX(severe_crash = '1') finds the rows, then DOC_ID_SET, PROJECT, GROUP_BY, COMBINE_GROUP_BY, BROKER_REDUCE (with the HAVING). The example would use a full scan (FILTER_FULL_SCAN) with a regex on every content.
The error rate touches 76,431 records with 0 values scanned in the filter, which is consistent with the star-tree in the sealed segments plus raw reading of the consuming ones. 

**Where Pinot remembers how far it read (ui-segment.png).** In the segment metadata: segment.realtime.startOffset = 0, endOffset = 25000, status = DONE (segment logs__0__0__...). There is no consumer group; after a restart Pinot continues after the last sealed segment and re-reads the consuming part.

**Late records without a watermark.** Nothing is ever closed: every query computes from all rows read so far, so a late record is just one more row and the next refresh counts it in its interval (Correct: 140/140 and 15/15 rows). The cost compared with Exercise 8: there is no "interval is complete" signal, old intervals can still change, and every refresh of every screen computes the panel again (here the cause of the bad p95 under 50 screens), whereas the stream computes once per micro-batch.

# 4. Output of check_all:

How I measured: on a laptop with 6 GB RAM (Docker gets about 3.8 GB via .wslconfig), 2 CPU cores for Pinot as required. The topic read did not finish within the default 5 minutes, so I raised the wait in pinotlib.py (_create_once) from 300 to 900 s; this only affects waiting for the initial read, not the measurements that follow. The full check_all of the example never finished on this machine; the example is compared with single queries in the Query Console.

**Result: NOT fast · scales · fresh · correct · new questions answered.** Fast fails only on p95 under load (639 ms and 590 ms); alone the panels answer in 44 ms and 25 ms, p50 under load is 55 ms and 35 ms. On 2 cores Pinot also builds star-trees and reads live records, which causes the tail.

```
tables logs created; Pinot reads the topic `logs` (2,100,800 records) into them
  ... all of the topic read after 191 s
  200 s  writing 2,000 live records/s into `logs` for 60 s; from 5 s on, 50 screens refresh the dashboard every 5 s (10 refreshes/s, both panels)
  252 s  450 dashboard refreshes done; waiting for the last answers
  262 s  119,400 live records written (5,985 late); waiting until Pinot has read them

THE CHECK: Pinot read the topic (2,100,800 records before the check) into logs in 191 s;
           then 119,400 live records in 60 s, 5,985 of them late (by up to 30 s),
           while 50 screens refreshed the dashboard every 5 s (10 refreshes/s, both panels).
THE TRUTH: counted over every live record written, late ones included, in 5 complete 10-second intervals:
           140 problems (crash report) and 15 rows (error rate).

FAST: each panel answers in at most 100 ms (p95), at 10 refreshes/s
  crash report: time per answer, 50 screens refreshing      p50 55 ms · p95 639 ms            NOT MET
    time per answer alone (one query, nothing else running) 44 ms
  error rate: time per answer, 50 screens refreshing        p50 35 ms · p95 590 ms            NOT MET
    time per answer alone (one query, nothing else running) 25 ms

SCALES: each panel touches at most 1,000,000 records per query (scanned to find the rows + read),
        so that it stays fast when the log grows
  crash report: records touched per query                   9,928                             MET
    values scanned to find the rows (filter)                84
    records read (the rows found)                           9,844
    values read to count them (aggregate)                   26,965
  error rate: records touched per query                     76,431                            MET
    values scanned to find the rows (filter)                0
    records read (the rows found)                           76,431
    values read to count them (aggregate)                   153,493

FRESH: a record counts on the dashboard at most 5 s after it was written (p95)
  delay until a live record counts (error rate)             p50 0.1 s · p95 0.9 s             MET

CORRECT: at least 99 % of the rows of each panel right, late records included
  crash report: rows right                                  140 of 140 (100.0 %)              MET
  error rate: rows right                                    15 of 15 (100.0 %)                MET

NEW QUESTIONS: answered from the table `logs` within 5 s, without changing any table
  what happened to one user? (their last 20 failures)       20 ms                             MET
  which IP addresses caused the most vulnerability alerts?  1,958 ms                          MET

COST: what the tables store
  logs: rows                                                2,220,200
  logs: size of its sealed segments                         484 MB

RESULT: NOT fast · scales · fresh · correct · new questions answered
```
