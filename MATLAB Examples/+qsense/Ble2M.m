classdef Ble2M < handle
    % Request/response protocol with a request queue and timeout
    % (Python: ble2m.Ble2M).
    %
    % Events (handlers are called as handler(sender, arg)):
    %   tx             arg: uint8 row vector, a packet to send to the device
    %   data           arg: struct(address, data)
    %   relayData      arg: struct(handle, address, data)   handle is the 0-based wire handle
    %   writeComplete  arg: struct(address, data)
    %
    % There is no lock: MATLAB callbacks (timers, serial) only run while MATLAB
    % is idle, so protocol state is never touched by two callbacks at once.

    properties (Constant)
        TIMEOUT = 5.0
    end

    properties
        connected = true
        maxPacketSize = qsense.MemMap.CTRL_SIZE + 7
        tx
        data
        relayData
        writeComplete
    end

    properties (Dependent)
        isBusy
    end

    properties (Access = private)
        state
        buffer
        address
        tmpAddress
        queue
        timer = []
    end

    methods
        function obj = Ble2M()
            obj.state = qsense.BleState.IDLE;
            obj.buffer = zeros(1, 0, 'uint8');
            obj.address = 0;
            obj.tmpAddress = 0;
            obj.queue = {};
            obj.tx = qsense.Event();
            obj.data = qsense.Event();
            obj.relayData = qsense.Event();
            obj.writeComplete = qsense.Event();
        end

        function delete(obj)
            obj.dispose();
        end

        function dispose(obj)
            % Cancel the timeout and drop the timer (which references this object).
            if ~isempty(obj.timer)
                obj.timer.stop();
                obj.timer = [];
            end
        end

        function tf = get.isBusy(obj)
            tf = obj.state ~= qsense.BleState.IDLE;
        end

        % ---- requests --------------------------------------------------
        function readMemory(obj, address, len)
            st = qsense.BleState;
            if obj.state == st.STREAMING
                return
            end
            if obj.state ~= st.IDLE
                obj.enqueue_(@() obj.readMemory(address, len), true);
                return
            end
            obj.state = st.READING;
            obj.address = address;
            obj.buffer = zeros(1, len, 'uint8');
            obj.send_(qsense.Opcode.READ, address, len);
        end

        function streamMemory(obj, address, len)
            st = qsense.BleState;
            if obj.state ~= st.IDLE
                obj.enqueue_(@() obj.streamMemory(address, len), true);
                return
            end
            obj.state = st.STREAMING;
            obj.queue = {};
            obj.address = address;
            obj.buffer = zeros(1, len, 'uint8');
            obj.send_(qsense.Opcode.STREAM, address, len);
        end

        function abort(obj)
            st = qsense.BleState;
            if obj.state ~= st.STREAMING && obj.state ~= st.IDLE
                obj.enqueue_(@() obj.abort(), true);
                return
            end
            obj.state = st.IDLE;
            obj.address = 0;
            obj.buffer = zeros(1, 0, 'uint8');
            obj.send_(qsense.Opcode.ABORT, 0, 0);
        end

        function hibernate(obj)
            obj.address = 0;
            obj.buffer = zeros(1, 0, 'uint8');
            obj.send_(qsense.Opcode.HIBERNATE, 0, 0);
        end

        function writeMemory(obj, address, data)
            st = qsense.BleState;
            data = uint8(data(:).');
            if obj.state == st.STREAMING
                return
            end
            if obj.state ~= st.IDLE
                obj.enqueue_(@() obj.writeMemory(address, data), true);
                return
            end
            obj.state = st.WRITING;
            obj.address = address;
            obj.buffer = data;
            chunk = obj.buffer(1:min(max(obj.maxPacketSize - 7, 0), numel(obj.buffer)));
            obj.send_(qsense.Opcode.DATA, address, numel(chunk), chunk);
        end

        function writeMemoryWithoutResponse(obj, address, data)
            data = uint8(data(:).');
            chunk = data(1:min(max(obj.maxPacketSize - 7, 0), numel(data)));
            obj.send_(qsense.Opcode.DATA_WITHOUT_RESPONSE, address, numel(chunk), chunk);
        end

        function relayWriteMemory(obj, handle, address, data, doQueue)
            % handle is the 0-based wire handle (255 = broadcast).
            if nargin < 5
                doQueue = false;
            end
            data = uint8(data(:).');
            if obj.state ~= qsense.BleState.IDLE || doQueue
                obj.enqueue_(@() obj.relayWriteMemory(handle, address, data), false);
                return
            end
            payload = [uint8(handle), data];
            obj.send_(qsense.Opcode.RELAY_WRITE, address, numel(payload), payload);
        end

        function relayReadMemory(obj, handle, address, len, doQueue)
            % handle is the 0-based wire handle (255 = broadcast).
            if nargin < 5
                doQueue = false;
            end
            st = qsense.BleState;
            if obj.state ~= st.IDLE || doQueue
                obj.enqueue_(@() obj.relayReadMemory(handle, address, len), false);
                return
            end
            if handle == 255
                obj.tmpAddress = address;
            else
                obj.tmpAddress = 0;
            end
            obj.startTimer_();
            obj.state = st.RELAY_READING;
            obj.address = address;
            obj.buffer = zeros(1, len + 1, 'uint8');
            obj.send_(qsense.Opcode.RELAY_READ, address, len + 1, uint8(handle));
        end

        % ---- responses -------------------------------------------------
        function receive(obj, raw)
            mm = qsense.MemMap;
            op = qsense.Opcode;
            st = qsense.BleState;

            rx = qsense.Packet.fromBytes(raw);
            if numel(rx.data) < rx.length
                return
            end
            extra = double(rx.type == op.RELAY_READ || rx.type == op.RELAY_WRITE);
            isStream = rx.address == mm.CONF_ADDR || rx.address == mm.DATA_ADDR;
            if isStream && rx.address > obj.address
                return    % unexpected stream packet
            end
            if rx.address < obj.address || ...
                    rx.address + rx.length > obj.address + numel(obj.buffer) + extra
                error('qsense:CorruptPacket', 'Corrupt packet received');
            end

            obj.stopTimer_();
            broadcast = false;
            savedState = obj.state;
            savedAddress = obj.address;
            if rx.type == op.RELAY_WRITE && obj.state ~= st.RELAY_READING
                broadcast = true;
                obj.state = st.RELAY_READING;
                obj.address = obj.tmpAddress;
            end

            endAddr = rx.address + rx.length;
            cur = obj.state;
            if cur == st.READING || cur == st.RELAY_READING
                obj.buffer = copyInto(obj.buffer, rx.address - obj.address, rx.data, rx.length);
                if endAddr == obj.address + numel(obj.buffer)
                    if cur == st.READING
                        obj.data.emit(obj, struct('address', obj.address, 'data', obj.buffer));
                    else
                        obj.relayData.emit(obj, struct('handle', double(obj.buffer(1)), ...
                            'address', obj.address, 'data', obj.buffer(2:end)));
                    end
                    % Set after the callbacks, so requests made inside them are queued.
                    obj.state = st.IDLE;
                end
            elseif cur == st.WRITING
                if endAddr == obj.address + numel(obj.buffer)
                    obj.writeComplete.emit(obj, struct('address', obj.address, 'data', obj.buffer));
                    obj.state = st.IDLE;
                else
                    index = endAddr - obj.address;
                    last = min(index + max(obj.maxPacketSize - 7, 0), numel(obj.buffer));
                    chunk = obj.buffer(index+1:last);
                    obj.send_(op.DATA, obj.address + index, numel(chunk), chunk);
                end
            elseif cur == st.STREAMING
                if isStream
                    obj.buffer = copyInto(obj.buffer, rx.address - obj.address, rx.data, rx.length);
                    if endAddr == obj.address + numel(obj.buffer)
                        obj.data.emit(obj, struct('address', obj.address, 'data', obj.buffer));
                    end
                else
                    qsense.debugLog('Corrupt BLE Packet');
                end
            end

            if broadcast
                obj.state = savedState;
                obj.address = savedAddress;
            end

            obj.dequeue_();
            if obj.state ~= st.IDLE && obj.state ~= st.STREAMING
                obj.startTimer_();
            end
        end
    end

    methods (Access = private)
        function startTimer_(obj)
            if isempty(obj.timer)
                obj.timer = qsense.RearmTimer(obj.TIMEOUT, @() obj.onTimeout_());
            end
            obj.timer.start();
        end

        function stopTimer_(obj)
            if ~isempty(obj.timer)
                obj.timer.stop();
            end
        end

        function onTimeout_(obj)
            obj.state = qsense.BleState.IDLE;
            obj.dequeue_();
        end

        function send_(obj, opcode, address, len, payload)
            if nargin < 5
                payload = uint8(0);
            end
            obj.tx.emit(obj, qsense.Packet(opcode, address, len, payload).toBytes());
        end

        function enqueue_(obj, fcn, withTimeout)
            obj.queue{end+1} = fcn;
            if withTimeout
                obj.startTimer_();
            end
        end

        function dequeue_(obj)
            if obj.state == qsense.BleState.IDLE && ~isempty(obj.queue)
                fcn = obj.queue{1};
                obj.queue(1) = [];
                fcn();
            end
        end
    end
end

function target = copyInto(target, offset, source, len)
% Slice assignment would silently grow the buffer; raise instead.
if offset < 0 || offset + len > numel(target) || len > numel(source)
    error('qsense:CorruptPacket', 'Corrupt packet received');
end
target(offset+1:offset+len) = source(1:len);
end
