/*
# PA Daily Features Batch 1 (counties 1-10)
Processes daily features for small-to-medium PA counties one at a time.
*/
SET statement_timeout = '600000';
SELECT refresh_daily_state_feature_for_location(CURRENT_DATE, 'PA', 'Adams', NULL);
SELECT refresh_daily_state_feature_for_location(CURRENT_DATE, 'PA', 'Armstrong', NULL);
SELECT refresh_daily_state_feature_for_location(CURRENT_DATE, 'PA', 'Bedford', NULL);
SELECT refresh_daily_state_feature_for_location(CURRENT_DATE, 'PA', 'Blair', NULL);
SELECT refresh_daily_state_feature_for_location(CURRENT_DATE, 'PA', 'Bradford', NULL);
SELECT refresh_daily_state_feature_for_location(CURRENT_DATE, 'PA', 'Butler', NULL);
SELECT refresh_daily_state_feature_for_location(CURRENT_DATE, 'PA', 'Carbon', NULL);
SELECT refresh_daily_state_feature_for_location(CURRENT_DATE, 'PA', 'Centre', NULL);
SELECT refresh_daily_state_feature_for_location(CURRENT_DATE, 'PA', 'Clarion', NULL);
SELECT refresh_daily_state_feature_for_location(CURRENT_DATE, 'PA', 'Clinton', NULL);
