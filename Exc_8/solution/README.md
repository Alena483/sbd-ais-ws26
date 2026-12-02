# 1. Decision  
**Architecture B** - one stream, watermark 30 s, output mode update. An alert is written as soon as a user has the 3rd severe crash in an interval, and a new version is written whenever the count changes.  
**Why** - the maximum lateness is 30 s, so a 30 s watermark keeps the state of an interval long enough for every late record. Result: no late row was dropped (0 in the Spark UI) and the report is 100 % correct. Alerts do not wait for the watermark, because in update mode a row is written as soon as it exists. There is only one code path and one result, so alerts and report cannot disagree.  
**What it costs** - the on-call engineer is not fully served (p95 is 31.1 s, but the limit is 20 s), because an alert can only be sent when the 3rd crash has arrived. If this crash is a late record (up to 30 s late), the alert is late too. The operations team is served. The report is 100 % correct, because the 30 s watermark is as long as the longest delay. No record was dropped. Records later than 30 s would be lost.  
Every reader of crash_alerts must handle many messages for one problem. There are two cases. An update has the same key and a new count. A repeat has the same key and the same count, written again after the restart. The pager keeps the first message per key. The operations team keeps the last one.
Alerts and report cannot disagree, because there is only one stream. But the first alert can show a smaller count than the final one
# 2. The query in Spark  
Spark works in micro-batches. In each batch it reads the new records from the topic logs. It updates the crash count for each 10-second interval and user, and writes the changed rows to crash_alerts. Only after writing it notes in the checkpoint that the batch is done. The batches run one after another without a pause.  
A batch takes mostly 2-5 s. So an alert comes a few seconds after the record that causes it. The first batch after the restart took about 15 s, because it had to catch up on the records that came while the query was stopped.
The Global Watermark Gap is about 32-35 s: 30 s of watermark plus one batch. Right after the restart it was 46-58 s (catching up). This gap does not delay the alerts in update mode. It only decides how long Spark keeps the state.
The rest of the delay (p50 8.3 s, p95 31.1 s) comes from late records. A problem whose 3rd crash arrives late cannot be alerted earlier. p95 is about 31 s, close to the maximum delay of 30 s.  
Both runs have the same query ID and different Run IDs. From the checkpoint the new run took: the place in Kafka where the old run stopped (it did not start at "latest"), the numbering of the batches, the counts (state). The state chart starts at about 2,500 rows, not at 0.
# 3. Pager  
In my run the pager ignored 43 repeats and 59 updates (745 messages -> 643 pages). Repeats - the micro-batch was written to Kafka, the query crashed before the checkpoint was updated, and after the restart the same batch was written again. Updates - in update mode a new message is written whenever the count of an interval and user changes (a further crash or a late record).  
# 4. Output of check_all
3 s  query started; writing 2,000 live records/s into `logs`
         watch it in the Spark UI (http://localhost:4040 -> Structured Streaming) and the topic crash_alerts in Kafka UI
   49 s  the query stopped right after writing alerts (simulated crash)
   52 s  query restarted from its checkpoint
  133 s  260,000 records written (13,015 late); waiting until the query has processed them

THE CHECK: 260,000 log records in 130 s, 13,015 of them late (by up to 30 s);
           your query was stopped once and restarted from its checkpoint.
THE TRUTH: 643 problems (a user with more than 2 severe crashes in one 10-second interval) in 8 intervals,
           counted over every record written, late ones included.

ON-CALL ENGINEER: a page at most 20 s after the interval ends, for 95 % of the problems
  delay of the page after the interval ends             p50 8.3 s · p95 31.1 s        NOT MET
  problems paged                                        643 of 643 (100.0 %)
  messages in crash_alerts → pages                      745 → 643
    ignored: repeats (written again after the restart)  43
    ignored: updates (a new count, same problem)        59

OPERATIONS TEAM: a correct report, at least 99 % of the rows right, late records included
  rows correct (right problem, right count)             643 of 643 (100.0 %)          MET
    missing: a problem not in the report                0
    wrong count                                         0
    extra: in the report, but not a problem             0
  read from                                             ops_view(messages)

RESULT: on-call engineer NOT served (p95 31.1 s, needs ≤ 20 s) · operations team served (100.0 % correct, needs ≥ 99 %)