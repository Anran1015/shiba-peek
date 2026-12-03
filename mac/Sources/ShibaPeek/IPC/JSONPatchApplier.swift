import Foundation

enum JSONPatchApplier {
    static func apply(
        _ patch: [String: Any],
        to root: inout Any
    ) -> Bool {
        guard
            let operation = patch["op"] as? String,
            let path = patch["path"] as? [Any]
        else {
            return false
        }

        if path.isEmpty {
            switch operation {
            case "add", "replace":
                guard let value = patch["value"] else { return false }
                root = value
                return true
            case "remove":
                root = NSNull()
                return true
            default:
                return false
            }
        }

        return apply(
            operation: operation,
            path: ArraySlice(path),
            value: patch["value"],
            to: &root
        )
    }

    private static func apply(
        operation: String,
        path: ArraySlice<Any>,
        value: Any?,
        to current: inout Any
    ) -> Bool {
        guard let component = path.first else { return false }
        let remaining = path.dropFirst()

        if let key = component as? String, key != "-" {
            guard var dictionary = current as? [String: Any] else {
                return false
            }

            if remaining.isEmpty {
                switch operation {
                case "add", "replace":
                    guard let value else { return false }
                    dictionary[key] = value
                case "remove":
                    dictionary.removeValue(forKey: key)
                default:
                    return false
                }
            } else {
                var child: Any
                if let existing = dictionary[key] {
                    child = existing
                } else if operation == "add" {
                    child = container(for: remaining.first)
                } else {
                    return false
                }

                guard apply(
                    operation: operation,
                    path: remaining,
                    value: value,
                    to: &child
                ) else {
                    return false
                }
                dictionary[key] = child
            }

            current = dictionary
            return true
        }

        guard var array = current as? [Any] else { return false }

        if let marker = component as? String, marker == "-" {
            guard remaining.isEmpty, operation == "add", let value else {
                return false
            }
            array.append(value)
            current = array
            return true
        }

        guard let number = component as? NSNumber else { return false }
        let index = number.intValue

        if remaining.isEmpty {
            switch operation {
            case "add":
                guard let value, index >= 0, index <= array.count else {
                    return false
                }
                array.insert(value, at: index)
            case "replace":
                guard let value, array.indices.contains(index) else {
                    return false
                }
                array[index] = value
            case "remove":
                guard array.indices.contains(index) else { return false }
                array.remove(at: index)
            default:
                return false
            }
        } else {
            guard array.indices.contains(index) else { return false }
            var child = array[index]
            guard apply(
                operation: operation,
                path: remaining,
                value: value,
                to: &child
            ) else {
                return false
            }
            array[index] = child
        }

        current = array
        return true
    }

    private static func container(for component: Any?) -> Any {
        if component is NSNumber || component as? String == "-" {
            return [Any]()
        }
        return [String: Any]()
    }
}
