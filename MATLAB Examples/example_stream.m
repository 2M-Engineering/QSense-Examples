% Example: scan with the dongle, stream from the first sensor that connects for 30 s,
% then shut down. Put the folder containing +qsense on the MATLAB path first.

comport = 'COM3';          % e.g. 'COM3' on Windows, '/dev/ttyACM0' on Linux
streamSeconds = 30;

% 1) Create the dongle.
dongle = qsense.Dongle(comport);

% 3) When a sensor connects, start streaming.
dongle.sensorConnected.add(@(~, channel) onSensorConnected(dongle, channel));

% 2) Start scanning.
dongle.startScanning();

% 4) Data is printed by onPacket while we wait. Callbacks only run while MATLAB
%    is idle, so pause() (not a busy loop) is required.
pause(streamSeconds);

% 5) Stop streaming, disconnect and close.
for i = 1:numel(dongle.devices)
    sensor = dongle.devices{i};
    if sensor.isStreaming
        sensor.stopStreaming();
    end
end
pause(0.5);                % let the abort command go out before disconnecting
dongle.disconnect();
pause(0.5);
dongle.close();

% ---- local functions -------------------------------------------------------
function onSensorConnected(dongle, channel)
    sensor = dongle.devices{channel};      % channels are 1-based in MATLAB
    fprintf('Sensor %s connected on channel %d\n', sensor.serialNumber, channel);
    sensor.streamPacketReceived.add(@onPacket);
    sensor.startStreaming();
end

function onPacket(sensor, packet)
    q = packet.quaternions;                % Nx4 [w x y z]
    acc = packet.acc;                      % Nx3
    gyr = packet.gyr;                      % Nx3
    if ~isempty(q),   q = q(1, :);   end
    if ~isempty(acc), acc = acc(1, :); end
    if ~isempty(gyr), gyr = gyr(1, :); end
    fprintf('%s %s quat=%s acc=%s gyr=%s\n', sensor.serialNumber, ...
        char(packet.timestamp, 'HH:mm:ss.SSS'), mat2str(q, 4), mat2str(acc, 4), mat2str(gyr, 4));
end
