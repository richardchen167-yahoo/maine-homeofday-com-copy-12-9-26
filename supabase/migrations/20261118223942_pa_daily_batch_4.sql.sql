/*
# PA Daily Features Batch 4
*/
SET statement_timeout = '600000';
SELECT refresh_daily_state_feature_for_location(CURRENT_DATE, 'PA', 'Mifflin', NULL);
SELECT refresh_daily_state_feature_for_location(CURRENT_DATE, 'PA', 'Montour', NULL);
SELECT refresh_daily_state_feature_for_location(CURRENT_DATE, 'PA', 'Perry', NULL);
SELECT refresh_daily_state_feature_for_location(CURRENT_DATE, 'PA', 'Pike', NULL);
SELECT refresh_daily_state_feature_for_location(CURRENT_DATE, 'PA', 'Potter', NULL);
