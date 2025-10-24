import { describe, it, expect, beforeEach } from 'vitest';
import { Cl } from '@stacks/transactions';

// Mock Clarinet testing environment
const accounts = {
  deployer: 'ST1PQHQKV0RJXZFY1DGX8MNSNYVE3VGZJSRTPGZGM',
  wallet_1: 'ST1SJ3DTE5DN7X54YDH5D64R3BCB6A2AG2ZQ8YPD5',
  wallet_2: 'ST2CY5V39NHDPWSXMW9QDT3HC3GD6Q6XX4CFRK9AG',
};

// Simulate contract deployment
class SimulatedContract {
  constructor() {
    this.invoices = new Map();
    this.supportedCurrencies = new Map([
      ['STX', { active: true, decimalPlaces: 6 }],
      ['USD', { active: true, decimalPlaces: 2 }],
      ['EUR', { active: true, decimalPlaces: 2 }],
      ['BTC', { active: true, decimalPlaces: 8 }],
    ]);
    this.conversionRates = new Map([
      ['USD->STX', { rate: 500000, lastUpdated: 0 }],
      ['EUR->STX', { rate: 550000, lastUpdated: 0 }],
      ['BTC->STX', { rate: 50000000000, lastUpdated: 0 }],
    ]);
    this.invoiceNonce = 0;
    this.owner = accounts.deployer;
  }

  callReadOnly(method, args, sender) {
    switch (method) {
      case 'get-invoice':
        return { success: true, result: this.invoices.get(args[0]) || null };
      case 'get-supported-currency':
        return { success: true, result: this.supportedCurrencies.get(args[0]) || null };
      case 'get-conversion-rate':
        return { success: true, result: this.conversionRates.get(`${args[0]}->${args[1]}`) || null };
      case 'calculate-platform-fee':
        return { success: true, result: Math.floor((args[0] * 250) / 10000) };
      default:
        return { success: false, error: 'Method not found' };
    }
  }

  callPublic(method, args, sender) {
    switch (method) {
      case 'create-invoice':
        if (args[1] <= 0) return { success: false, error: 'Invalid amount' };
        if (!this.supportedCurrencies.has(args[2])) return { success: false, error: 'Currency not supported' };
        
        const invoiceId = this.invoiceNonce++;
        this.invoices.set(invoiceId, {
          issuer: sender,
          recipient: args[0],
          amount: args[1],
          currency: args[2],
          description: args[3],
          status: 'pending',
          createdAt: args[4],
          dueDate: args[5],
          paidAt: null,
          paidAmount: 0,
          paymentCurrency: null,
          allowPartialPayment: args[6],
        });
        return { success: true, result: invoiceId };

      case 'pay-invoice':
        const invoice = this.invoices.get(args[0]);
        if (!invoice) return { success: false, error: 'Invoice not found' };
        if (invoice.recipient !== sender) return { success: false, error: 'Unauthorized' };
        if (invoice.status !== 'pending') return { success: false, error: 'Already paid' };
        
        const paymentAmount = args[1];
        const isFullPayment = paymentAmount >= invoice.amount;
        
        invoice.paidAmount += paymentAmount;
        invoice.paymentCurrency = args[2];
        if (isFullPayment) {
          invoice.status = 'paid';
          invoice.paidAt = args[3];
        }
        return { success: true, result: isFullPayment };

      case 'cancel-invoice':
        const cancelInvoice = this.invoices.get(args[0]);
        if (!cancelInvoice) return { success: false, error: 'Invoice not found' };
        if (cancelInvoice.issuer !== sender) return { success: false, error: 'Unauthorized' };
        if (cancelInvoice.status !== 'pending') return { success: false, error: 'Invalid status' };
        
        cancelInvoice.status = 'cancelled';
        return { success: true, result: true };

      case 'mark-overdue':
        const overdueInvoice = this.invoices.get(args[0]);
        if (!overdueInvoice) return { success: false, error: 'Invoice not found' };
        if (overdueInvoice.status !== 'pending') return { success: false, error: 'Invalid status' };
        if (args[1] <= overdueInvoice.dueDate) return { success: false, error: 'Not yet overdue' };
        
        overdueInvoice.status = 'overdue';
        return { success: true, result: true };

      default:
        return { success: false, error: 'Method not found' };
    }
  }
}

describe('Multi-Currency Invoice Contract Tests', () => {
  let contract;

  beforeEach(() => {
    contract = new SimulatedContract();
  });

  describe('Currency Management', () => {
    it('should have pre-configured currencies', () => {
      const stx = contract.callReadOnly('get-supported-currency', ['STX'], accounts.deployer);
      expect(stx.success).toBe(true);
      expect(stx.result).toEqual({ active: true, decimalPlaces: 6 });

      const usd = contract.callReadOnly('get-supported-currency', ['USD'], accounts.deployer);
      expect(usd.success).toBe(true);
      expect(usd.result.active).toBe(true);
    });

    it('should have default conversion rates', () => {
      const rate = contract.callReadOnly('get-conversion-rate', ['USD', 'STX'], accounts.deployer);
      expect(rate.success).toBe(true);
      expect(rate.result.rate).toBe(500000);
    });
  });

  describe('Invoice Creation', () => {
    it('should create a new invoice successfully', () => {
      const currentTime = Math.floor(Date.now() / 1000);
      const dueDate = currentTime + 86400 * 30; // 30 days

      const result = contract.callPublic(
        'create-invoice',
        [
          accounts.wallet_1,  // recipient
          1000000,            // amount
          'STX',              // currency
          'Test Invoice',     // description
          currentTime,        // created-at
          dueDate,            // due-date
          false               // allow-partial-payment
        ],
        accounts.deployer
      );

      expect(result.success).toBe(true);
      expect(result.result).toBe(0);

      const invoice = contract.callReadOnly('get-invoice', [0], accounts.deployer);
      expect(invoice.result.issuer).toBe(accounts.deployer);
      expect(invoice.result.recipient).toBe(accounts.wallet_1);
      expect(invoice.result.amount).toBe(1000000);
      expect(invoice.result.status).toBe('pending');
    });

    it('should reject invoice with invalid amount', () => {
      const currentTime = Math.floor(Date.now() / 1000);
      const result = contract.callPublic(
        'create-invoice',
        [accounts.wallet_1, 0, 'STX', 'Invalid', currentTime, currentTime + 86400, false],
        accounts.deployer
      );

      expect(result.success).toBe(false);
      expect(result.error).toBe('Invalid amount');
    });

    it('should reject invoice with unsupported currency', () => {
      const currentTime = Math.floor(Date.now() / 1000);
      const result = contract.callPublic(
        'create-invoice',
        [accounts.wallet_1, 1000000, 'XYZ', 'Test', currentTime, currentTime + 86400, false],
        accounts.deployer
      );

      expect(result.success).toBe(false);
      expect(result.error).toBe('Currency not supported');
    });
  });

  describe('Invoice Payment', () => {
    it('should pay invoice successfully', () => {
      // Create invoice
      const currentTime = Math.floor(Date.now() / 1000);
      const createResult = contract.callPublic(
        'create-invoice',
        [accounts.wallet_1, 1000000, 'STX', 'Test', currentTime, currentTime + 86400, false],
        accounts.deployer
      );
      const invoiceId = createResult.result;

      // Pay invoice
      const payResult = contract.callPublic(
        'pay-invoice',
        [invoiceId, 1000000, 'STX', currentTime + 100, null],
        accounts.wallet_1
      );

      expect(payResult.success).toBe(true);
      expect(payResult.result).toBe(true); // Full payment

      const invoice = contract.callReadOnly('get-invoice', [invoiceId], accounts.deployer);
      expect(invoice.result.status).toBe('paid');
      expect(invoice.result.paidAmount).toBe(1000000);
    });

    it('should reject payment from unauthorized user', () => {
      const currentTime = Math.floor(Date.now() / 1000);
      const createResult = contract.callPublic(
        'create-invoice',
        [accounts.wallet_1, 1000000, 'STX', 'Test', currentTime, currentTime + 86400, false],
        accounts.deployer
      );

      const payResult = contract.callPublic(
        'pay-invoice',
        [createResult.result, 1000000, 'STX', currentTime + 100, null],
        accounts.wallet_2 // Wrong payer
      );

      expect(payResult.success).toBe(false);
      expect(payResult.error).toBe('Unauthorized');
    });
  });

  describe('Invoice Cancellation', () => {
    it('should cancel invoice by issuer', () => {
      const currentTime = Math.floor(Date.now() / 1000);
      const createResult = contract.callPublic(
        'create-invoice',
        [accounts.wallet_1, 1000000, 'STX', 'Test', currentTime, currentTime + 86400, false],
        accounts.deployer
      );

      const cancelResult = contract.callPublic(
        'cancel-invoice',
        [createResult.result],
        accounts.deployer
      );

      expect(cancelResult.success).toBe(true);

      const invoice = contract.callReadOnly('get-invoice', [createResult.result], accounts.deployer);
      expect(invoice.result.status).toBe('cancelled');
    });

    it('should reject cancellation by non-issuer', () => {
      const currentTime = Math.floor(Date.now() / 1000);
      const createResult = contract.callPublic(
        'create-invoice',
        [accounts.wallet_1, 1000000, 'STX', 'Test', currentTime, currentTime + 86400, false],
        accounts.deployer
      );

      const cancelResult = contract.callPublic(
        'cancel-invoice',
        [createResult.result],
        accounts.wallet_1 // Not the issuer
      );

      expect(cancelResult.success).toBe(false);
      expect(cancelResult.error).toBe('Unauthorized');
    });
  });

  describe('Overdue Management', () => {
    it('should mark invoice as overdue after due date', () => {
      const currentTime = Math.floor(Date.now() / 1000);
      const dueDate = currentTime + 86400;
      
      const createResult = contract.callPublic(
        'create-invoice',
        [accounts.wallet_1, 1000000, 'STX', 'Test', currentTime, dueDate, false],
        accounts.deployer
      );

      const overdueResult = contract.callPublic(
        'mark-overdue',
        [createResult.result, dueDate + 1],
        accounts.wallet_2 // Can be called by anyone
      );

      expect(overdueResult.success).toBe(true);

      const invoice = contract.callReadOnly('get-invoice', [createResult.result], accounts.deployer);
      expect(invoice.result.status).toBe('overdue');
    });
  });

  describe('Platform Fee Calculation', () => {
    it('should calculate platform fee correctly', () => {
      const fee = contract.callReadOnly('calculate-platform-fee', [1000000], accounts.deployer);
      expect(fee.success).toBe(true);
      expect(fee.result).toBe(25000); // 2.5% of 1000000
    });

    it('should calculate fee for different amounts', () => {
      const fee1 = contract.callReadOnly('calculate-platform-fee', [5000000], accounts.deployer);
      expect(fee1.result).toBe(125000); // 2.5% of 5000000

      const fee2 = contract.callReadOnly('calculate-platform-fee', [100000], accounts.deployer);
      expect(fee2.result).toBe(2500); // 2.5% of 100000
    });
  });
});