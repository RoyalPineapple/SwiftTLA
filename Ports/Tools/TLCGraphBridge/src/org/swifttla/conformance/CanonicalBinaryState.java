package org.swifttla.conformance;

import java.io.ByteArrayOutputStream;
import java.io.DataOutputStream;
import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.Comparator;
import java.util.List;

import tlc2.tool.TLCState;
import tlc2.value.impl.BoolValue;
import tlc2.value.impl.FcnRcdValue;
import tlc2.value.impl.IntValue;
import tlc2.value.impl.ModelValue;
import tlc2.value.impl.RecordValue;
import tlc2.value.impl.SetEnumValue;
import tlc2.value.impl.StringValue;
import tlc2.value.impl.TupleValue;
import tlc2.value.impl.Value;

/** Complete value identity for the versioned graph-evidence wire contract. */
final class CanonicalBinaryState {
    private static final byte[] VERSION = "STLASV01".getBytes(StandardCharsets.US_ASCII);
    private static final byte[] VIEW_VERSION = "STLAVW01".getBytes(StandardCharsets.US_ASCII);
    private static final String STRING_PREFIX = "__SwiftTLA_UTF8_V1__";
    private static final boolean DECODE_FORMAL_STRINGS =
            "utf8-v1".equals(System.getProperty("swifttla.tlc.string-encoding"));
    private static final String INT64_TAG = STRING_PREFIX + "INT64";
    private static final boolean DECODE_CONFIGURED_INT64 =
            "int64-v1".equals(System.getProperty("swifttla.tlc.integer-encoding"));
    private static final Comparator<byte[]> BYTES = Arrays::compareUnsigned;

    private CanonicalBinaryState() { }

    static byte[] encode(TLCState state) throws IOException {
        ByteArrayOutputStream bytes = new ByteArrayOutputStream();
        DataOutputStream output = new DataOutputStream(bytes);
        output.write(VERSION);
        String[] names = state.getVarsAsStrings().clone();
        Arrays.sort(names, (left, right) -> BYTES.compare(utf8(left), utf8(right)));
        output.writeInt(names.length);
        for (String name : names) {
            string(output, name);
            Object binding = state.lookup(name);
            if (!(binding instanceof Value)) {
                throw new IOException("TLC state contains a non-Value binding: " + name);
            }
            output.write(value((Value) binding));
        }
        return bytes.toByteArray();
    }

    static byte[] encodeView(Value view) throws IOException {
        ByteArrayOutputStream bytes = new ByteArrayOutputStream();
        DataOutputStream output = new DataOutputStream(bytes);
        output.write(VIEW_VERSION);
        output.writeInt(1);
        string(output, "View");
        output.write(value(view));
        return bytes.toByteArray();
    }

    private static byte[] value(Value input) throws IOException {
        ByteArrayOutputStream bytes = new ByteArrayOutputStream();
        DataOutputStream payload = new DataOutputStream(bytes);
        int tag;
        if (input instanceof IntValue) {
            tag = 1;
            payload.writeLong(((IntValue) input).val);
        } else if (input instanceof BoolValue) {
            tag = 2;
            payload.writeByte(((BoolValue) input).val ? 1 : 0);
        } else if (input instanceof StringValue) {
            tag = 3;
            String value = ((StringValue) input).val.toString();
            payload.write(utf8(DECODE_FORMAL_STRINGS ? decodeFormalString(value) : value));
        } else if (input instanceof ModelValue) {
            tag = 4;
            payload.write(utf8(((ModelValue) input).val.toString()));
        } else if (input instanceof TupleValue) {
            Value[] members = ((TupleValue) input).elems;
            Long integer = configuredInt64OrNull(input);
            if (integer != null) {
                tag = 1;
                payload.writeLong(integer);
            } else {
                tag = 6;
                payload.writeInt(members.length);
                for (Value member : members) { payload.write(value(member)); }
            }
        } else if (input instanceof RecordValue) {
            RecordValue record = (RecordValue) input;
            if (record.names.length == 0) { return value(new TupleValue(new Value[0])); }
            String[] names = new String[record.names.length];
            for (int index = 0; index < names.length; index++) {
                names[index] = record.names[index].toString();
            }
            return record(names, record.values);
        } else if (input instanceof FcnRcdValue) {
            return function((FcnRcdValue) input);
        } else {
            Value function = input.toFcnRcd();
            if (function instanceof FcnRcdValue) { return value(function); }
            Value converted = input.toSetEnum();
            if (!(converted instanceof SetEnumValue)) {
                throw new IOException("unsupported TLC state value kind: " + input.getKindString());
            }
            tag = 5;
            SetEnumValue set = (SetEnumValue) converted;
            List<byte[]> members = new ArrayList<>(set.elems.size());
            for (int index = 0; index < set.elems.size(); index++) {
                members.add(value(set.elems.elementAt(index)));
            }
            members.sort(BYTES);
            int unique = 0;
            byte[] previous = null;
            for (byte[] member : members) {
                if (previous == null || !Arrays.equals(previous, member)) { unique++; }
                previous = member;
            }
            payload.writeInt(unique);
            previous = null;
            for (byte[] member : members) {
                if (previous == null || !Arrays.equals(previous, member)) { payload.write(member); }
                previous = member;
            }
        }
        return wrap(tag, bytes.toByteArray());
    }

    private static Long configuredInt64OrNull(Value input) throws IOException {
        if (!DECODE_CONFIGURED_INT64) { return null; }
        Value tuple = input instanceof FcnRcdValue ? input.toTuple() : input;
        if (!(tuple instanceof TupleValue)) { return null; }
        Value[] members = ((TupleValue) tuple).elems;
        if (members.length == 0 || !(members[0] instanceof StringValue)
                || !INT64_TAG.equals(((StringValue) members[0]).val.toString())) { return null; }
        return configuredInt64(members);
    }

    private static long configuredInt64(Value[] members) throws IOException {
        if (members.length != 5) {
            throw new IOException("malformed configured Int64");
        }
        long result = 0;
        for (int index = 1; index < members.length; index++) {
            if (!(members[index] instanceof IntValue)) {
                throw new IOException("malformed configured Int64 limb");
            }
            int limb = ((IntValue) members[index]).val;
            int minimum = index == 1 ? Short.MIN_VALUE : 0;
            int maximum = index == 1 ? Short.MAX_VALUE : 65535;
            if (limb < minimum || limb > maximum) {
                throw new IOException("out-of-range configured Int64 limb");
            }
            result = result * 65536 + limb;
        }
        return result;
    }

    private static String decodeFormalString(String value) throws IOException {
        if (!value.startsWith(STRING_PREFIX)) {
            if (value.chars().anyMatch(character -> character > 127)) {
                throw new IOException("unencoded non-ASCII TLC state string");
            }
            return value;
        }
        String hex = value.substring(STRING_PREFIX.length());
        if ((hex.length() & 1) != 0) { throw new IOException("malformed formal string encoding"); }
        byte[] bytes = new byte[hex.length() / 2];
        for (int index = 0; index < bytes.length; index++) {
            int high = Character.digit(hex.charAt(index * 2), 16);
            int low = Character.digit(hex.charAt(index * 2 + 1), 16);
            if (high < 0 || low < 0
                    || hex.charAt(index * 2) > 127 || hex.charAt(index * 2 + 1) > 127
                    || (hex.charAt(index * 2) >= 'a' && hex.charAt(index * 2) <= 'f')
                    || (hex.charAt(index * 2 + 1) >= 'a' && hex.charAt(index * 2 + 1) <= 'f')) {
                throw new IOException("malformed formal string encoding");
            }
            bytes[index] = (byte) ((high << 4) | low);
        }
        String decoded = new String(bytes, StandardCharsets.UTF_8);
        if (!Arrays.equals(bytes, decoded.getBytes(StandardCharsets.UTF_8))
                || (decoded.chars().allMatch(CanonicalBinaryState::isLiteralASCII)
                    && !decoded.startsWith(STRING_PREFIX))) {
            throw new IOException("noncanonical formal string encoding");
        }
        return decoded;
    }

    private static boolean isLiteralASCII(int character) {
        return (character >= 32 && character <= 126)
                || character == '\t' || character == '\n' || character == '\f' || character == '\r';
    }

    private static byte[] function(FcnRcdValue function) throws IOException {
        Value[] values = function.values;
        if (values.length == 0) { return value(new TupleValue(new Value[0])); }
        if (function.intv != null && function.intv.low == 1 && function.intv.high == values.length) {
            return value(new TupleValue(values));
        }
        Value[] keys = function.domain;
        if (keys == null) {
            keys = new Value[values.length];
            for (int index = 0; index < values.length; index++) {
                keys[index] = IntValue.gen(function.intv.low + index);
            }
        }
        Value[] indexed = new Value[values.length];
        boolean tuple = true;
        boolean record = true;
        String[] names = new String[values.length];
        for (int index = 0; index < keys.length; index++) {
            if (tuple) {
                Long ordinal = keys[index] instanceof IntValue
                        ? Long.valueOf(((IntValue) keys[index]).val) : configuredInt64OrNull(keys[index]);
                if (ordinal == null || ordinal < 1 || ordinal > values.length
                        || indexed[ordinal.intValue() - 1] != null) {
                    tuple = false;
                } else {
                    indexed[ordinal.intValue() - 1] = values[index];
                }
            }
            if (keys[index] instanceof StringValue) {
                String name = ((StringValue) keys[index]).val.toString();
                names[index] = DECODE_FORMAL_STRINGS ? decodeFormalString(name) : name;
            } else {
                record = false;
            }
        }
        if (tuple) { return value(new TupleValue(indexed)); }
        if (record) { return record(names, values); }
        List<byte[][]> entries = new ArrayList<>(keys.length);
        for (int index = 0; index < keys.length; index++) {
            entries.add(new byte[][] {value(keys[index]), value(values[index])});
        }
        entries.sort((left, right) -> BYTES.compare(left[0], right[0]));
        for (int index = 1; index < entries.size(); index++) {
            if (Arrays.equals(entries.get(index - 1)[0], entries.get(index)[0])) {
                throw new IOException("duplicate canonical function key");
            }
        }
        ByteArrayOutputStream bytes = new ByteArrayOutputStream();
        DataOutputStream output = new DataOutputStream(bytes);
        output.writeInt(entries.size());
        for (byte[][] entry : entries) {
            output.write(entry[0]);
            output.write(entry[1]);
        }
        return wrap(8, bytes.toByteArray());
    }

    private static byte[] record(String[] names, Value[] values) throws IOException {
        Integer[] order = new Integer[names.length];
        for (int index = 0; index < order.length; index++) { order[index] = index; }
        Arrays.sort(order, (left, right) -> BYTES.compare(utf8(names[left]), utf8(names[right])));
        ByteArrayOutputStream bytes = new ByteArrayOutputStream();
        DataOutputStream output = new DataOutputStream(bytes);
        output.writeInt(order.length);
        for (int index : order) {
            string(output, names[index]);
            output.write(value(values[index]));
        }
        return wrap(7, bytes.toByteArray());
    }

    private static byte[] wrap(int tag, byte[] payload) throws IOException {
        ByteArrayOutputStream bytes = new ByteArrayOutputStream(payload.length + 5);
        DataOutputStream output = new DataOutputStream(bytes);
        output.writeByte(tag);
        output.writeInt(payload.length);
        output.write(payload);
        return bytes.toByteArray();
    }

    private static void string(DataOutputStream output, String value) throws IOException {
        byte[] bytes = utf8(value);
        output.writeInt(bytes.length);
        output.write(bytes);
    }

    private static byte[] utf8(String value) {
        return value.getBytes(StandardCharsets.UTF_8);
    }
}
