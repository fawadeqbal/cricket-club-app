import { Injectable } from '@nestjs/common';
import { Errors } from '../../common/errors/app.exception.js';
import { InjectDb } from '../../database/database.module.js';
import type { Db } from '../../database/database.types.js';
import {
  type AdminPlanView,
  type PlanView,
  planView,
} from './billing.views.js';
import type { UpdatePlanDto } from './dto/admin-billing.dto.js';
import { type PlanChanges, PlansRepository } from './plans.repository.js';

/** The plan catalogue (legacy row rules: anyone reads plans, the owner admin edits them). */
@Injectable()
export class PlansService {
  constructor(
    @InjectDb() private readonly db: Db,
    private readonly plans: PlansRepository,
  ) {}

  async list(): Promise<PlanView[]> {
    return (await this.plans.list(this.db)).map(planView);
  }

  /** For the admin panel: each plan with how many clubs are on it. */
  async adminList(): Promise<AdminPlanView[]> {
    const [rows, counts] = await Promise.all([
      this.plans.list(this.db),
      this.plans.clubCounts(this.db),
    ]);
    return rows.map((p) => ({ ...planView(p), clubs: counts.get(p.id) ?? 0 }));
  }

  /** Prices, limits, feature switches, trial and grace days. */
  async update(id: string, dto: UpdatePlanDto): Promise<AdminPlanView> {
    const changes = Object.fromEntries(
      Object.entries(dto).filter(([, v]) => v !== undefined),
    ) as PlanChanges;
    const row = Object.keys(changes).length
      ? await this.plans.update(this.db, id, changes)
      : await this.plans.byId(this.db, id);
    if (!row) throw Errors.notFound('Plan not found', 'PLAN_NOT_FOUND');
    const counts = await this.plans.clubCounts(this.db);
    return { ...planView(row), clubs: counts.get(row.id) ?? 0 };
  }
}
