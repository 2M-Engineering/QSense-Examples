function ts = localNowSeconds()
%LOCALNOWSECONDS The original sends LOCAL time as the 'unix' time; this is deliberate.
ts = qsense.unixTimestampFromDatetime(datetime('now'));
end
