//
//  PriceHistoryService.swift
//  Pecunia
//
//  Historical prices of securities, looked up by ISIN.
//

import Foundation

struct PricePoint {
    let date: Date;
    let price: Double;
}

struct PriceHistory {
    let points: [PricePoint];
    // nil if the provider does not tell in which currency (or unit, e.g. percent for bonds) it quotes.
    let currency: String?;
    let source: String;
    let fetched = Date();

    // Histories end with the last quote at fetch time, so they go stale while the app stays open.
    var isCurrent: Bool {
        return Date().timeIntervalSince(fetched) < 4 * 3600;
    }

    // Sorted by date, with one point per time.
    init(points: [PricePoint], currency: String?, source: String) {
        var sorted: [PricePoint] = [];
        for point in points.sorted(by: { $0.date < $1.date }) where point.date != sorted.last?.date {
            sorted.append(point);
        }
        self.points = sorted;
        self.currency = currency;
        self.source = source;
    }
}

enum PriceHistoryError: LocalizedError {
    case notFound;
    case unexpectedResponse(String);

    var errorDescription: String? {
        switch self {
        case .notFound:
            return NSLocalizedString("AP2372", comment: "Kein Kursverlauf");
        case .unexpectedResponse(let source):
            return String(format: NSLocalizedString("AP2375", comment: "Unerwartete Antwort von %@"), source);
        }
    }
}

protocol PriceHistoryProvider {
    func history(isin: String, currency: String?) async throws -> PriceHistory;
}

private func fetch(_ url: URL, source: String) async throws -> Data {
    let request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15);
    let (data, response) = try await URLSession.shared.data(for: request);
    guard let status = (response as? HTTPURLResponse)?.statusCode else {
        throw PriceHistoryError.unexpectedResponse(source);
    }
    if status == 404 {
        throw PriceHistoryError.notFound;
    }
    if status != 200 {
        logError("Price history request %@ failed with status %d", arguments: url.absoluteString as NSString, status);
        throw PriceHistoryError.unexpectedResponse(source);
    }
    return data;
}

private func unexpectedResponse(_ data: Data, source: String) -> PriceHistoryError {
    logError("Unexpected price history response from %@: %@", arguments: source as NSString,
             (String(data: data.prefix(200), encoding: .utf8) ?? "") as NSString);
    return PriceHistoryError.unexpectedResponse(source);
}

// Covers ETFs and stocks, not funds or bonds.
struct JustETFProvider: PriceHistoryProvider {
    static let currencies = ["EUR", "USD", "CHF", "GBP"];

    func history(isin: String, currency: String?) async throws -> PriceHistory {
        let quoteCurrency = currency.flatMap { JustETFProvider.currencies.contains($0) ? $0 : nil } ?? "EUR";
        var components = URLComponents(string: "https://www.justetf.com/api/etfs/\(isin)/performance-chart")!;
        components.queryItems = [
            URLQueryItem(name: "locale", value: "en"),
            URLQueryItem(name: "currency", value: quoteCurrency),
            URLQueryItem(name: "valuesType", value: "MARKET_VALUE"),
            URLQueryItem(name: "reduceData", value: "false"),
            URLQueryItem(name: "includeDividends", value: "false"),
            URLQueryItem(name: "features", value: "DIVIDENDS"),
        ];
        let data = try await fetch(components.url!, source: "justETF");
        guard let points = JustETFProvider.parse(data) else {
            throw unexpectedResponse(data, source: "justETF");
        }
        return PriceHistory(points: points, currency: quoteCurrency, source: "justETF");
    }

    static func parse(_ data: Data) -> [PricePoint]? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let series = root["series"] as? [[String: Any]] else {
            return nil;
        }
        let formatter = DateFormatter();
        formatter.locale = Locale(identifier: "en_US_POSIX");
        formatter.dateFormat = "yyyy-MM-dd";
        return series.compactMap { entry in
            guard let day = entry["date"] as? String, let date = formatter.date(from: day),
                  let price = (entry["value"] as? [String: Any])?["raw"] as? Double else {
                return nil;
            }
            return PricePoint(date: date, price: price);
        }
    }
}

// Covers funds and bonds too. Quotes in the currency of its default exchange and does not name it.
struct INGProvider: PriceHistoryProvider {
    func history(isin: String, currency: String?) async throws -> PriceHistory {
        let url = URL(string: "https://component-api.wertpapiere.ing.de/api/v1/charts/shm/\(isin)?timeRange=Maximum")!;
        let data = try await fetch(url, source: "ING");
        guard let points = INGProvider.parse(data) else {
            throw unexpectedResponse(data, source: "ING");
        }
        return PriceHistory(points: points, currency: nil, source: "ING");
    }

    static func parse(_ data: Data) -> [PricePoint]? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let instruments = root["instruments"] as? [[String: Any]],
              let rows = instruments.first?["data"] as? [[Any]] else {
            return nil;
        }
        return rows.compactMap { row in
            guard row.count >= 2, let millis = row[0] as? Double, let price = row[1] as? Double else {
                return nil;
            }
            return PricePoint(date: Date(timeIntervalSince1970: millis / 1000), price: price);
        }
    }
}

@MainActor
final class PriceHistoryService {
    static let shared = PriceHistoryService();

    private let providers: [PriceHistoryProvider] = [JustETFProvider(), INGProvider()];
    private var cache: [String: PriceHistory] = [:];

    // Returns the full history of the first provider that knows the security.
    // Throws `PriceHistoryError.notFound` if none does, otherwise the error of the last provider.
    func history(isin: String, currency: String?) async throws -> PriceHistory {
        let key = isin + "/" + (currency ?? "");
        if let cached = cache[key], cached.isCurrent {
            return cached;
        }

        var lastError: Error = PriceHistoryError.notFound;
        for provider in providers {
            do {
                let history = try await provider.history(isin: isin, currency: currency);
                if history.points.count > 1 {
                    cache[key] = history;
                    return history;
                }
            } catch PriceHistoryError.notFound {
            } catch is CancellationError {
                throw CancellationError();
            } catch let error as URLError where error.code == .cancelled {
                throw CancellationError();
            } catch {
                logError("Price history request for %@ failed: %@", arguments: isin as NSString, error.localizedDescription as NSString);
                lastError = error;
            }
        }
        throw lastError;
    }
}
