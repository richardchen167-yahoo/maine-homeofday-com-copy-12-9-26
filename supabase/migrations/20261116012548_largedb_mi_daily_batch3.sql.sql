/*
# MI daily features batch 3 (group_size 5)
*/
SELECT refresh_daily_state_features_batched(CURRENT_DATE, 'MI', 5) AS written;