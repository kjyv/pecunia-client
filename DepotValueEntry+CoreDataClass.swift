//
//  DepotValueEntry+CoreDataClass.swift
//  Pecunia
//
//  Created by Frank Emminghaus on 25.05.21.
//  Copyright © 2021 Frank Emminghaus. All rights reserved.
//
//

import Foundation
import CoreData
import HBCI4Swift

@objc(DepotValueEntry)
public class DepotValueEntry: NSManagedObject {
    public class func createWithHBCIData(balance:HBCICustodyAccountBalance, context:NSManagedObjectContext) -> DepotValueEntry {
        let result = NSEntityDescription.insertNewObject(forEntityName: "DepotValueEntry", into: context) as! DepotValueEntry;
        result.accountNumber = balance.accountNumber;
        result.bankCode = balance.bankCode;
        result.date = balance.date;
        // Without a total from the bank the value stays unknown, so the snapshot does not go into the history.
        result.depotValue = nil;
        if let depotValue = balance.depotValue {
            result.depotValue = depotValue.value;
            result.depotValueCurrency = depotValue.currency;
        }
        result.prepDate = balance.prepDate;
        let calendar = Calendar.init(identifier: Calendar.Identifier.gregorian);
        let day = calendar.component(Calendar.Component.day, from: balance.date);
        let month = calendar.component(Calendar.Component.month, from: balance.date);
        let year = calendar.component(Calendar.Component.year, from: balance.date);
        result.day = Int32(year*10000 + month*100 + day);
        
        for instrument in balance.instruments {
            result.addToInstruments(Instrument.createWithHBCIData(instrument: instrument, context: context));
        }
        return result;
    }

    // Makes this snapshot the one the depot view shows and keeps it in the value history of the account.
    // The history holds one snapshot per day, so a later fetch on the same day replaces the earlier one.
    @objc func store(in account: BankAccount) {
        guard let context = managedObjectContext else {
            return;
        }
        // Stores of model version 20 and older have only the current snapshot.
        if let current = account.depotValueEntry, current != self, current.historyAccount == nil {
            if current.depotValue == nil {
                context.delete(current);
            } else {
                current.historyAccount = account;
            }
        }
        if depotValue != nil {
            for case let entry as DepotValueEntry in account.depotHistory ?? [] where entry != self && entry.day == day {
                context.delete(entry);
            }
            historyAccount = account;
        }
        self.account = account;
    }

    // Positions without a buy price have no known change, so their value is left out.
    func depotChange() -> NSDecimalNumber {
        var oldValue = NSDecimalNumber.zero;
        var valueWithoutBuyPrice = NSDecimalNumber.zero;
        var hasBuyPrice = false;
        if let instruments = self.instruments {
            for instrument in instruments.allObjects as! [Instrument] {
                if let startPrice = instrument.startPrice, let totalNumber = instrument.totalNumber {
                    oldValue = oldValue.adding(startPrice.multiplying(by: totalNumber));
                    hasBuyPrice = true;
                } else if let value = instrument.depotValue {
                    valueWithoutBuyPrice = valueWithoutBuyPrice.adding(value);
                }
            }
        }
        if let depotValue = self.depotValue, hasBuyPrice {
            return depotValue.subtracting(valueWithoutBuyPrice).subtracting(oldValue);
        } else {
            return NSDecimalNumber.zero;
        }
    }
    
    public override func value(forKey key: String) -> Any? {
        if key.contains("depotChange") {
            return self.depotChange();
        }
        return super.value(forKey: key);
    }

}
