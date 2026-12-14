import { Controller, Get, Inject } from '@nestjs/common';
import { ApiOperation, ApiTags } from '@nestjs/swagger';
import {
  HealthCheck,
  HealthCheckService,
  HealthIndicatorService,
} from '@nestjs/terminus';
import type pg from 'pg';
import { PG_POOL } from '../../database/database.module.js';
import { Public } from '../access/access.decorators.js';

@ApiTags('health')
@Controller('health')
export class HealthController {
  constructor(
    private readonly health: HealthCheckService,
    private readonly indicators: HealthIndicatorService,
    @Inject(PG_POOL) private readonly pool: pg.Pool,
  ) {}

  @Get()
  @Public()
  @ApiOperation({
    summary: 'Liveness: 200 while the process runs (container health check)',
  })
  live(): { status: 'ok' } {
    return { status: 'ok' };
  }

  @Get('ready')
  @Public()
  @HealthCheck()
  @ApiOperation({ summary: 'Readiness: also checks the database' })
  ready() {
    return this.health.check([
      async () => {
        const db = this.indicators.check('database');
        try {
          await this.pool.query('select 1');
          return db.up();
        } catch (err) {
          return db.down({ message: (err as Error).message });
        }
      },
    ]);
  }
}
