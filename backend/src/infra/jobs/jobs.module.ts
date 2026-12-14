import { type DynamicModule, Global, Module } from '@nestjs/common';
import { ScheduleModule } from '@nestjs/schedule';
import { JobRunner } from './job-runner.service.js';

@Global()
@Module({ providers: [JobRunner], exports: [JobRunner] })
export class JobsModule {
  /** With `enabled` false (tests, extra API instances) @Cron methods never fire. */
  static forRoot(enabled: boolean): DynamicModule {
    return {
      module: JobsModule,
      imports: enabled ? [ScheduleModule.forRoot()] : [],
    };
  }
}
