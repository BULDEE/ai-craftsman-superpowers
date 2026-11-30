import { HttpAccountGateway } from '../infrastructure/http-account-gateway';

export type AccountId = string & { readonly __brand: 'AccountId' };

export class Account {
  private constructor(readonly id: AccountId, private readonly balance: number) {}

  static open(id: AccountId): Account {
    return new Account(id, 0);
  }

  async persist(gateway: HttpAccountGateway): Promise<void> {
    await gateway.put(this.id, this.balance);
  }
}
