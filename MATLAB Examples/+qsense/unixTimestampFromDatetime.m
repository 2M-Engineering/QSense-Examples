function ts = unixTimestampFromDatetime(t)
%UNIXTIMESTAMPFROMDATETIME Seconds between 1970-01-01 and t's wall-clock value.
%   No timezone conversion is applied. The result is wrapped to 32 bits.
t.TimeZone = '';
ts = mod(fix(seconds(t - datetime(1970, 1, 1))), 2^32);
end
