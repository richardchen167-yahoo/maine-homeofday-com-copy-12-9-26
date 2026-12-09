/*
# MI daily features batch 2 (group_size 10)
# Process 10 more locations for daily state features
*/
SELECT refresh_daily_state_features_batched(CURRENT_DATE, 'MI', 10) AS written;